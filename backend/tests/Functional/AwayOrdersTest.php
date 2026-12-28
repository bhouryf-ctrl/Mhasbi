<?php

namespace App\Tests\Functional;

/** À emporter et livraison : une commande sans table, avec sa propre addition, comptée dans les ventes du jour. */
final class AwayOrdersTest extends ApiTestCase
{
    /** @var array<string, int> */
    private array $articles;

    private const CLIENT = ['name' => 'Amira', 'phone' => '20 123 456', 'address' => '12 rue de Marseille'];

    private function setUpCafe(): void
    {
        $this->loginAs($this->createCafe('Café des Arts'));
        $this->articles = array_column($this->api('GET', '/api/articles'), 'id', 'name');
        $this->api('PATCH', '/api/articles/'.$this->articles['Cappuccino'], ['salePrice' => 3_000]);
        $this->api('PATCH', '/api/settings', ['salesMode' => 'room']);
        self::assertResponseIsSuccessful();
    }

    private function take(array $more): array
    {
        return $this->api('POST', '/api/orders/away', $more + ['kind' => 'takeaway', 'lines' => [['articleId' => $this->articles['Cappuccino'], 'quantity' => 2]]]);
    }

    private function pay(array $orders, int $amount, array $more = []): array
    {
        return $this->api('POST', '/api/orders/away/pay', $more + ['orders' => $orders, 'payments' => [['method' => 'cash', 'amount' => $amount]]]);
    }

    /** @return list<array<string, mixed>> */
    private function today(): array
    {
        return $this->api('GET', '/api/orders?status=today&away=1');
    }

    public function testATakeawayOrderIsPreparedPaidAndHanded(): void
    {
        $this->setUpCafe();
        $o = $this->take(['clientRef' => 'tel-1']);
        self::assertResponseStatusCodeSame(201);
        self::assertSame(['takeaway', null, 6_000, 'validated'], [$o['away'], $o['tableId'], $o['total'], $o['status']]);
        // Sans nom, le numéro du ticket sert à appeler le client
        self::assertSame('À emporter · n° '.$o['ticketNumber'], $o['table']);
        self::assertSame($o['id'], $this->take(['clientRef' => 'tel-1'])['id']);

        // La préparation la voit ; une application pas encore à jour ne la reçoit pas dans les tables
        self::assertSame([$o['id']], array_column($this->api('GET', '/api/orders/kitchen'), 'id'));
        self::assertSame([], $this->api('GET', '/api/orders?status=today'));
        self::assertCount(1, $this->today());

        // Réglée d'avance : elle reste à préparer, puis à remettre
        self::assertSame(6_000, $this->pay([$o['id']], 6_000, ['payRef' => 'p1'])['paidTotal']);
        self::assertSame(6_000, $this->pay([$o['id']], 6_000, ['payRef' => 'p1'])['paidTotal']);
        self::assertResponseIsSuccessful();
        self::assertNull($this->today()[0]['servedAt']);
        $this->pay([$o['id']], 6_000, ['payRef' => 'p2']);
        self::assertResponseStatusCodeSame(422);
        $this->api('POST', "/api/orders/{$o['id']}/ready", []);
        $this->api('POST', "/api/orders/{$o['id']}/delivered", []);
        self::assertResponseIsSuccessful();
        self::assertNotNull($this->today()[0]['servedAt']);
        self::assertSame([], $this->api('GET', '/api/orders/kitchen'));
    }

    public function testADeliveryWithItsFeeAndTheMoneyOfTheCourier(): void
    {
        $this->setUpCafe();
        $first = $this->take(self::CLIENT + ['kind' => 'delivery', 'fee' => 2_500]);
        self::assertResponseStatusCodeSame(201);
        self::assertSame([8_500, 'À livrer · Amira', '20123456'], [$first['total'], $first['table'], $first['phone']]);
        // Les frais ne se préparent pas
        self::assertCount(1, $this->api('GET', '/api/orders/kitchen')[0]['lines']);
        self::assertSame(2_500, $this->api('GET', '/api/orders/away/form')['fee']);
        self::assertNotContains('Frais de livraison', array_column($this->api('GET', '/api/orders/articles'), 'name'));

        // Le client rappelle : son nom et son adresse reviennent avec son téléphone
        $known = $this->api('GET', '/api/orders/away/customer?phone=20.123.456');
        self::assertSame(['name' => 'Amira', 'address' => '12 rue de Marseille', 'orders' => 1], $known);
        self::assertSame(0, $this->api('GET', '/api/orders/away/customer?phone=99999999')['orders']);

        $second = $this->take(['kind' => 'delivery', 'name' => 'Sami', 'fee' => 2_500] + self::CLIENT);
        foreach ([$first, $second] as $o) {
            self::assertNotNull($this->api('POST', "/api/orders/{$o['id']}/depart", ['courier' => 'Karim'])['departedAt']);
        }
        self::assertSame('Karim', $this->api('GET', '/api/orders/away/form')['couriers'][0]);
        // Partie par erreur
        self::assertNull($this->api('POST', "/api/orders/{$second['id']}/depart", [])['departedAt']);
        $this->api('POST', "/api/orders/{$second['id']}/depart", ['courier' => 'Karim']);

        // Le livreur rapporte tout d'un coup
        self::assertSame(17_000, $this->pay([$first['id'], $second['id']], 17_000, ['handed' => true])['paidTotal']);
        foreach ($this->today() as $o) {
            self::assertTrue($o['paid']);
            self::assertNotNull($o['servedAt']);
        }
        $this->api('POST', "/api/orders/{$first['id']}/depart", ['courier' => 'Karim']);
        self::assertResponseStatusCodeSame(422);

        $sale = array_values(array_filter($this->api('GET', '/api/closures'), static fn (array $c) => 'Commandes à table' === $c['register']))[0];
        self::assertSame(17_000, $sale['cashAmount']);
        $servers = $this->api('GET', '/api/analytics/servers?period=day&date='.$sale['businessDate']);
        self::assertSame(['takeaway' => ['revenue' => 0, 'orders' => 0], 'delivery' => ['revenue' => 17_000, 'orders' => 2]], $servers['away']);
        self::assertSame(0, $servers['unassigned']['revenue']);
        self::assertSame(0, $servers['guests']['uncounted']);

        $this->rawGet("/api/orders/{$first['id']}/ticket");
        self::assertStringContainsString('12 rue de Marseille', (string) $this->client->getResponse()->getContent());
        self::assertStringContainsString('Frais de livraison', (string) $this->client->getResponse()->getContent());
    }

    public function testAPrepaidDeliveryStillHasToLeave(): void
    {
        $this->setUpCafe();
        $o = $this->take(self::CLIENT + ['kind' => 'delivery']);
        $this->api('POST', "/api/orders/{$o['id']}/ready", []);
        $this->pay([$o['id']], 6_000);
        self::assertNull($this->today()[0]['servedAt']);
        $this->api('POST', "/api/orders/{$o['id']}/depart", ['courier' => 'Karim']);
        self::assertResponseIsSuccessful();
        // Une commande de table ne se règle pas ici
        $table = $this->api('PUT', '/api/tables', ['count' => 1])['tables'][0]['id'];
        $t = $this->api('POST', '/api/orders', ['tableId' => $table, 'lines' => [['articleId' => $this->articles['Cappuccino'], 'quantity' => 1]]]);
        $this->pay([$t['id']], 3_000);
        self::assertResponseStatusCodeSame(422);
        $this->api('POST', "/api/orders/{$t['id']}/depart", ['courier' => 'Karim']);
        self::assertResponseStatusCodeSame(422);
        // La livraison en cours ne rend aucune table occupée
        self::assertSame([$t['id']], array_column($this->api('GET', "/api/tables/$table/bill")['orders'], 'id'));
    }

    public function testWhatIsRefused(): void
    {
        $this->setUpCafe();
        foreach ([
            [['kind' => 'delivery', 'name' => 'Amira'], 'le nom, le téléphone et l\'adresse'],
            [['phone' => '123'], 'au moins 8 chiffres'],
            [['kind' => 'table'], 'À emporter'],
            [['wantedAt' => (new \DateTimeImmutable('-1 hour'))->format(\DATE_ATOM)], 'déjà passée'],
            [['wantedAt' => (new \DateTimeImmutable('+2 days'))->format(\DATE_ATOM)], 'aujourd\'hui'],
            [self::CLIENT + ['kind' => 'delivery', 'fee' => 900_000], 'Frais de livraison'],
            [['lines' => []], 'au moins un article'],
        ] as [$body, $message]) {
            $error = $this->take($body);
            self::assertResponseStatusCodeSame(422, $message);
            self::assertStringContainsString($message, json_encode($error, \JSON_UNESCAPED_UNICODE | \JSON_UNESCAPED_SLASHES));
        }
        self::assertSame([], $this->today());
    }

    public function testAnOrderForLaterWaitsItsTurnInPreparation(): void
    {
        $this->setUpCafe();
        // Heure demandée dans la même journée de vente, à toute heure du test
        $wanted = new \DateTimeImmutable('+50 minutes');
        $later = $this->take(['name' => 'Tard', 'wantedAt' => $wanted->format(\DATE_ATOM)]);
        if (422 === $this->client->getResponse()->getStatusCode()) {
            // Juste avant la fin de la journée de vente, l'heure tombe sur le lendemain : refusée
            self::assertSame([], $this->today());

            return;
        }
        self::assertSame($wanted->format('H:i'), (new \DateTimeImmutable($later['wantedAt']))->format('H:i'));
        $now = $this->take(['name' => 'Vite']);
        self::assertSame([$now['id'], $later['id']], array_column($this->api('GET', '/api/orders/kitchen'), 'id'));
    }

    public function testAnOrderTakenAndPaidOfflineArrivesOnce(): void
    {
        $this->setUpCafe();
        $body = self::CLIENT + ['kind' => 'takeaway', 'clientRef' => 'tel-1', 'takenAt' => (new \DateTimeImmutable('-1 minute'))->format(\DATE_ATOM), 'wantedAt' => (new \DateTimeImmutable('-1 minute'))->format(\DATE_ATOM)];
        $o = $this->take($body);
        self::assertResponseStatusCodeSame(201);
        self::assertSame($o['id'], $this->take($body)['id']);
        self::assertSame(6_000, $this->pay([], 6_000, ['orderRefs' => ['tel-1'], 'payRef' => 'p1', 'handed' => true])['paidTotal']);
        self::assertNotNull($this->today()[0]['servedAt']);
    }

    public function testAnEmployeeTakesAndCashesButOnlyTheManagerCancels(): void
    {
        $this->setUpCafe();
        $account = $this->api('POST', '/api/accounts', ['email' => 'serveur@example.test', 'name' => 'Karim', 'role' => 'employee']);
        self::assertResponseIsSuccessful();
        $this->logout();
        $password = $account['temporaryPassword'];
        $this->useToken($this->api('POST', '/api/login', ['email' => 'serveur@example.test', 'password' => $password])['token']);
        $this->api('PATCH', '/api/me', ['currentPassword' => $password, 'newPassword' => $password.'-personnel']);
        $o = $this->take(self::CLIENT + ['kind' => 'delivery']);
        self::assertResponseStatusCodeSame(201);
        $this->api('GET', '/api/orders/away/form');
        self::assertResponseIsSuccessful();
        $this->api('GET', '/api/orders/away/customer?phone=20123456');
        self::assertResponseIsSuccessful();
        $this->api('POST', "/api/orders/{$o['id']}/depart", ['courier' => 'Karim']);
        self::assertResponseIsSuccessful();
        $this->api('POST', "/api/orders/{$o['id']}/cancel", ['reason' => 'Erreur']);
        self::assertResponseStatusCodeSame(403);
        $this->pay([$o['id']], 6_000, ['handed' => true]);
        self::assertResponseIsSuccessful();
    }
}
