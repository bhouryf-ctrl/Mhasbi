<?php

namespace App\Tests\Functional;

/** Carte de fidélité : visites ou montant, article offert à 0 DT, ticket annulé qui ne compte plus. */
final class LoyaltyTest extends ApiTestCase
{
    /** @var array<string, int> */
    private array $articles;

    private function setUpCafe(string $mode = 'room', array $program = []): void
    {
        $this->loginAs($this->createCafe('Café des Arts'));
        $this->articles = array_column($this->api('GET', '/api/articles'), 'id', 'name');
        $this->api('PATCH', '/api/articles/'.$this->articles['Cappuccino'], ['salePrice' => 3_000]);
        $this->api('PATCH', '/api/articles/'.$this->articles['Expresso'], ['salePrice' => 1_000]);
        $this->api('PATCH', '/api/settings', ['salesMode' => $mode]);
        $this->api('PUT', '/api/loyalty/program', $program + ['active' => true, 'mode' => 'visits', 'goal' => 2]);
        self::assertResponseIsSuccessful();
    }

    private function take(int $quantity = 2): array
    {
        return $this->api('POST', '/api/orders/away', ['kind' => 'takeaway', 'lines' => [['articleId' => $this->articles['Cappuccino'], 'quantity' => $quantity]]]);
    }

    private function pay(array $orders, int $amount, array $loyalty, array $more = []): array
    {
        return $this->api('POST', '/api/orders/away/pay', $more + ['orders' => $orders, 'loyalty' => $loyalty, 'payments' => [['method' => 'cash', 'amount' => $amount]]]);
    }

    private function sell(array $loyalty, array $more = []): array
    {
        return $this->api('POST', '/api/till/sell', $more + ['payment' => 'cash', 'loyalty' => $loyalty, 'lines' => [['articleId' => $this->articles['Cappuccino'], 'quantity' => 2]]]);
    }

    private function card(string $phone = '20123456'): array
    {
        $s = $this->api('GET', '/api/loyalty/member?phone='.$phone);

        return [$s['known'], $s['progress'], $s['gifts']];
    }

    public function testTheTenthVisitGivesAFreeDish(): void
    {
        $this->setUpCafe();
        self::assertSame(['mode' => 'visits', 'goal' => 2, 'maxPrice' => null], $this->api('GET', '/api/me')['loyalty']);
        self::assertSame([false, 0, 0], $this->card());
        $this->pay([$this->take()['id']], 6_000, ['phone' => '20 123 456', 'name' => 'Amira']);
        self::assertResponseIsSuccessful();
        self::assertSame([true, 1, 0], $this->card());
        // Pas encore de cadeau : rien n'est encaissé
        $order = $this->take();
        $this->pay([$order['id']], 3_000, ['phone' => '20123456', 'gift' => ['orderId' => $order['id'], 'lineId' => $order['lines'][0]['id']]]);
        self::assertResponseStatusCodeSame(422);
        $this->pay([$order['id']], 6_000, ['phone' => '+216 20 123 456']);
        self::assertResponseIsSuccessful();
        self::assertSame([true, 0, 1], $this->card());

        $order = $this->take();
        $gift = ['phone' => '20123456', 'gift' => ['orderId' => $order['id'], 'lineId' => $order['lines'][0]['id']]];
        $paid = $this->pay([$order['id']], 3_000, $gift, ['payRef' => 'r1']);
        self::assertResponseIsSuccessful();
        self::assertSame(3_000, $paid['paidTotal']);
        self::assertSame([['Cappuccino', 1, 3_000], ['Cappuccino · offert', 1, 0]], array_map(static fn ($l) => [$l['label'], $l['quantity'], $l['amount']], $paid['orders'][0]['lines']));
        self::assertSame([true, 1, 0], $this->card());
        // Le même encaissement reçu deux fois ne prend ni deux cadeaux ni deux visites
        $this->pay([$order['id']], 3_000, $gift, ['payRef' => 'r1']);
        self::assertResponseIsSuccessful();
        self::assertSame([true, 1, 0], $this->card());

        // Six cappuccinos sortis, cinq payés
        $sale = array_values(array_filter($this->api('GET', '/api/closures'), static fn ($c) => 'Commandes à table' === $c['register']))[0];
        self::assertSame([15_000, 6, 15_000], [$sale['totalCollected'], $sale['lines'][0]['quantity'], $sale['lines'][0]['amount']]);
        $page = $this->api('GET', '/api/loyalty');
        self::assertSame([1, 3, 15_000, 1, 3_000], [$page['members'], $page['month']['visits'], $page['month']['amount'], $page['month']['gifts'], $page['month']['giftValue']]);
        self::assertSame(['Amira', '20123456', 1], [$page['list'][0]['name'], $page['list'][0]['phone'], $page['list'][0]['progress']]);
        self::assertCount(1, $this->api('GET', '/api/loyalty?q=ami')['list']);
        self::assertCount(0, $this->api('GET', '/api/loyalty?q=sami')['list']);
        $card = $this->api('GET', '/api/loyalty/members/'.$page['list'][0]['id']);
        self::assertSame(['earn', 'gift', 'earn', 'earn'], array_column($card['moves'], 'kind'));

        $this->api('DELETE', '/api/loyalty/members/'.$page['list'][0]['id']);
        self::assertResponseIsSuccessful();
        self::assertSame([false, 0, 0], $this->card());
    }

    public function testATableBillCountsOneVisitAndTheMoneySpent(): void
    {
        $this->setUpCafe('room', ['mode' => 'amount', 'goal' => 10_000, 'maxPrice' => 1_000]);
        $table = $this->api('PUT', '/api/tables', ['count' => 1])['tables'][0]['id'];
        $take = fn (string $name) => $this->api('POST', '/api/orders', ['tableId' => $table, 'lines' => [['articleId' => $this->articles[$name], 'quantity' => 2]]]);
        $take('Cappuccino');
        $take('Cappuccino');
        self::assertResponseIsSuccessful();
        $this->api('POST', "/api/tables/$table/bill", ['payments' => [['method' => 'card', 'amount' => 12_000]], 'loyalty' => ['phone' => '20123456']]);
        self::assertResponseIsSuccessful();
        self::assertSame([true, 2_000, 1], $this->card());

        // Au-dessus du prix du cadeau : refusé ; l'expresso passe
        $cappuccino = $take('Cappuccino');
        $expresso = $take('Expresso');
        $pay = fn (array $order, int $amount) => $this->api('POST', "/api/tables/$table/bill", ['orders' => [$cappuccino['id'], $expresso['id']], 'payments' => [['method' => 'cash', 'amount' => $amount]],
            'loyalty' => ['phone' => '20123456', 'gift' => ['orderId' => $order['id'], 'lineId' => $order['lines'][0]['id']]]]);
        $pay($cappuccino, 5_000);
        self::assertResponseStatusCodeSame(422);
        // Une somme fausse annule aussi le cadeau
        $pay($expresso, 8_000);
        self::assertResponseStatusCodeSame(422);
        self::assertSame([true, 2_000, 1], $this->card());
        $pay($expresso, 7_000);
        self::assertResponseIsSuccessful();
        self::assertSame([true, 9_000, 0], $this->card());
        self::assertSame(2, $this->api('GET', '/api/loyalty')['month']['visits']);
    }

    public function testTheTillAndACancelledTicket(): void
    {
        $this->setUpCafe('register');
        $this->sell(['phone' => '20123456']);
        $second = $this->sell(['phone' => '20123456'], ['clientRef' => 'a']);
        $this->sell(['phone' => '20123456'], ['clientRef' => 'a']);
        self::assertSame([true, 0, 1], $this->card());
        $gift = ['phone' => '20123456', 'gift' => ['articleId' => $this->articles['Cappuccino']]];
        $third = $this->sell($gift, ['clientRef' => 'b']);
        self::assertResponseIsSuccessful();
        self::assertSame(3_000, $third['total']);
        self::assertSame([true, 1, 0], $this->card());
        self::assertSame($third['id'], $this->sell($gift, ['clientRef' => 'b'])['id']);
        self::assertSame([true, 1, 0], $this->card());
        $this->sell($gift, ['clientRef' => 'c']);
        self::assertResponseStatusCodeSame(422);

        // Le ticket du cadeau annulé rend le cadeau ; celui d'une visite la retire
        $this->api('POST', '/api/till/tickets/'.$third['id'].'/cancel', ['reason' => 'Erreur']);
        self::assertResponseIsSuccessful();
        self::assertSame([true, 0, 1], $this->card());
        $this->api('POST', '/api/till/tickets/'.$second['id'].'/cancel', ['reason' => 'Erreur']);
        self::assertSame([true, 1, 0], $this->card());
    }

    public function testClosedCardAndRights(): void
    {
        $this->setUpCafe();
        $this->api('PUT', '/api/loyalty/program', ['active' => true, 'mode' => 'visits', 'goal' => 1]);
        self::assertResponseStatusCodeSame(422);
        $this->api('GET', '/api/loyalty/member?phone=12');
        self::assertResponseStatusCodeSame(422);
        $this->api('PUT', '/api/loyalty/program', ['active' => false, 'mode' => 'visits', 'goal' => 5]);
        self::assertNull($this->api('GET', '/api/me')['loyalty']);
        // Carte fermée entre-temps : on encaisse quand même, sans la visite
        $this->pay([$this->take()['id']], 6_000, ['phone' => '20123456']);
        self::assertResponseIsSuccessful();
        self::assertSame(0, $this->api('GET', '/api/loyalty')['members']);

        $this->api('PUT', '/api/loyalty/program', ['active' => true, 'mode' => 'visits', 'goal' => 5]);
        $account = $this->api('POST', '/api/accounts', ['email' => 'serveur@example.test', 'name' => 'Rim', 'role' => 'employee']);
        $this->logout();
        $password = $account['temporaryPassword'];
        $this->useToken($this->api('POST', '/api/login', ['email' => 'serveur@example.test', 'password' => $password])['token']);
        $this->api('PATCH', '/api/me', ['currentPassword' => $password, 'newPassword' => $password.'-personnel']);
        $this->api('GET', '/api/loyalty');
        self::assertResponseStatusCodeSame(403);
        $this->api('PUT', '/api/loyalty/program', ['active' => false]);
        self::assertResponseStatusCodeSame(403);
        self::assertSame([false, 0, 0], $this->card());
    }
}
