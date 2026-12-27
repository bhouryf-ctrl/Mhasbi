<?php

namespace App\Tests\Functional;

use App\Enum\BusinessType;

/** Défauts trouvés en essayant Mhasbi métier par métier : chiffres faux, article au poids à table, ventes après la clôture. */
final class TradeFixesTest extends ApiTestCase
{
    /** @return array<string, int> articles par nom */
    private function shop(BusinessType $type = BusinessType::Cafe, string $mode = 'register'): array
    {
        $this->loginAs($this->createCafe('Essai métiers', null, $type));
        $this->api('PATCH', '/api/settings', ['salesMode' => $mode]);
        self::assertResponseIsSuccessful();

        return array_column($this->api('GET', '/api/articles'), 'id', 'name');
    }

    private function statement(?string $month = null): array
    {
        $report = $this->api('GET', '/api/reports/month?month='.($month ?? date('Y-m')));
        self::assertResponseIsSuccessful();

        return $report['incomeStatement'];
    }

    public function testStartingStockIsNotAProfit(): void
    {
        $this->shop();
        $article = $this->api('POST', '/api/articles', ['name' => 'Savon', 'salePrice' => 5_000, 'stock' => ['quantity' => 100, 'unitCost' => 2_000]]);
        self::assertResponseStatusCodeSame(201);
        $product = self::byName($this->api('GET', '/api/stock')['products'], 'Savon');
        self::assertSame([100, 200_000], [$product['quantity'], $product['value']]);
        self::assertSame(['opening'], array_column($this->api('GET', '/api/stock/'.$product['id'].'/movements')['movements'], 'type'));
        self::assertSame([0, 0], [$this->statement()['costOfGoodsSold']['total'], $this->statement()['result']]);

        // Comptabilité générale : un apport de l'exploitant, pas une baisse des achats
        $balance = array_column($this->api('GET', '/api/accounting/ledger')['balance'], null, 'account');
        self::assertSame([200_000, 200_000], [$balance['37']['debit'], $balance['101']['credit']]);
        self::assertArrayNotHasKey('6037', $balance);

        // Personne physique : compte de l'exploitant ; société : capital
        foreach (['individual' => ['108', '101'], 'company' => ['101', '108']] as $form => [$used, $unused]) {
            $this->api('PATCH', '/api/settings', ['legalForm' => $form]);
            self::assertResponseIsSuccessful();
            $ledger = $this->api('GET', '/api/accounting/ledger');
            $balance = array_column($ledger['balance'], null, 'account');
            self::assertSame(200_000, $balance[$used]['credit']);
            self::assertArrayNotHasKey($unused, $balance);
            self::assertSame(array_sum(array_column($balance, 'debit')), array_sum(array_column($balance, 'credit')));
        }

        // Ensuite, une vente coûte et un vrai écart d'inventaire compte
        $this->api('POST', '/api/till/sell', ['lines' => [['articleId' => $article['id'], 'quantity' => 10]], 'payment' => 'cash']);
        self::assertResponseIsSuccessful();
        $this->api('POST', '/api/inventory', ['counts' => [['productId' => $product['id'], 'counted' => 85]]]);
        $cogs = $this->statement()['costOfGoodsSold'];
        self::assertSame([20_000, 10_000], [$cogs['sales'], $cogs['inventory']]);
    }

    public function testFirstInventoryIsTheStartingStockEvenAfterACancelledOne(): void
    {
        $this->shop();
        $id = $this->api('POST', '/api/products', ['name' => 'Riz', 'unit' => 'g'])['id'];
        $batch = $this->api('POST', '/api/inventory', ['counts' => [['productId' => $id, 'counted' => 5_000]]])['batch'];
        $this->api('POST', "/api/inventory/$batch/cancel");
        self::assertResponseIsSuccessful();
        $this->api('POST', '/api/inventory', ['counts' => [['productId' => $id, 'counted' => 4_000]]]);
        self::assertSame(['opening', 'opening', 'opening'], array_column($this->api('GET', "/api/stock/$id/movements")['movements'], 'type'));
        $this->api('POST', '/api/inventory', ['counts' => [['productId' => $id, 'counted' => 4_500]]]);
        self::assertSame('inventory', $this->api('GET', "/api/stock/$id/movements")['movements'][0]['type']);
    }

    public function testTicketTypedLineByLineNeverCountsTheDayTwice(): void
    {
        $articles = $this->shop(mode: 'ticket');
        $this->api('PATCH', '/api/articles/'.$articles['Expresso'], ['salePrice' => 1_000]);
        $day = $this->api('GET', '/api/day/finish')['date'];
        $count = ['register' => 'Soir', 'businessDate' => $day, 'lines' => [['articleId' => $articles['Expresso'], 'quantity' => 40]]];
        $sold = fn (): int => array_sum(array_map(static fn (array $c) => null === $c['check'] ? (int) $c['totalCollected'] : 0, $this->api('GET', '/api/closures')));

        // Compté, puis le total du ticket, puis ses lignes recopiées
        $counted = $this->api('POST', '/api/closures/count', $count);
        self::assertResponseStatusCodeSame(201);
        $ticket = $this->api('POST', '/api/closures/total', ['businessDate' => $day, 'totalCollected' => 45_000]);
        $lines = ['lines' => [['label' => 'EXPRESSO', 'quantity' => 45, 'amount' => 45_000, 'articleId' => $articles['Expresso']]]];
        $ticket = $this->api('PUT', '/api/closures/'.$ticket['id'], $lines);
        self::assertResponseIsSuccessful();
        self::assertSame([5_000, true], [$ticket['check']['gap'], $ticket['ticket']]);
        self::assertSame(40_000, $sold());

        // Comptage supprimé : le ticket devient la vente, et un nouveau comptage est comparé au lieu de s'ajouter
        $this->api('DELETE', '/api/closures/'.$counted['id']);
        self::assertSame(45_000, $sold());
        $ticket = $this->api('PUT', '/api/closures/'.$ticket['id'], $lines);
        self::assertNull($ticket['check']);
        $this->api('POST', '/api/closures/count', $count);
        self::assertResponseStatusCodeSame(201);
        self::assertSame(40_000, $sold());
    }

    public function testEmployeeWithoutEntryDateIsNotOwedPastMonths(): void
    {
        $this->shop();
        $this->api('POST', '/api/employees', ['name' => 'Sami', 'monthlySalary' => 900_000]);
        self::assertResponseIsSuccessful();
        $past = (new \DateTimeImmutable('first day of -3 months'))->format('Y-m');
        self::assertSame([0, 0], [$this->statement($past)['salaries']['due'], $this->statement($past)['result']]);
        self::assertSame(900_000, $this->statement()['salaries']['due']);
        self::assertNotContains('payroll_open', array_column($this->api('GET', '/api/payroll/alerts')['alerts'], 'kind'));

        // Avec une date d'entrée ancienne, les mois passés sont bien attendus
        $this->api('POST', '/api/employees', ['name' => 'Leila', 'monthlySalary' => 800_000, 'hiredOn' => $past.'-01']);
        self::assertSame(800_000, $this->statement($past)['salaries']['due']);
        self::assertContains('payroll_open', array_column($this->api('GET', '/api/payroll/alerts')['alerts'], 'kind'));
    }

    public function testArticleSoldByWeightIsOrderedAtTheTableWithItsWeight(): void
    {
        $articles = $this->shop(BusinessType::TeaRoom, 'room');
        $baklawa = $articles['Baklawa (au kilo)'];
        $this->api('PATCH', '/api/articles/'.$baklawa, ['salePrice' => 45_000]);
        $table = $this->api('PUT', '/api/tables', ['count' => 2, 'taxId' => '1234567/A/M/000'])['tables'][0];
        self::assertResponseIsSuccessful();
        self::assertTrue(array_column($this->api('GET', '/api/orders/articles'), 'soldByWeight', 'id')[$baklawa]);

        // Serveur : les grammes pesés
        $this->api('POST', '/api/orders', ['tableId' => $table['id'], 'lines' => [['articleId' => $baklawa, 'quantity' => 1]]]);
        self::assertResponseStatusCodeSame(422);
        $order = $this->api('POST', '/api/orders', ['tableId' => $table['id'], 'lines' => [['articleId' => $baklawa, 'quantity' => 2, 'grams' => 350]]]);
        self::assertResponseStatusCodeSame(201);
        self::assertSame([31_500, 'Baklawa (au kilo) · 350 g', 2], [$order['total'], $order['lines'][0]['label'], $order['lines'][0]['quantity']]);
        $sale = self::byName($this->api('GET', '/api/closures'), 'Commandes à table', 'register');
        self::assertSame([700, 31_500], [$sale['lines'][0]['quantity'], $sale['lines'][0]['amount']]);

        // Client : une part choisie sur la carte, jamais un kilo sans le savoir
        $path = parse_url($table['url'], \PHP_URL_PATH);
        $this->client->request('GET', $path);
        $html = (string) $this->client->getResponse()->getContent();
        self::assertStringContainsString('45,000 DT / kg', $html);
        preg_match('/const session = "([^"]+)"/', $html, $m);
        $send = function (array $line) use ($path, $m): array {
            $this->client->request('POST', $path.'/orders', server: ['CONTENT_TYPE' => 'application/json'], content: json_encode(['lines' => [$line], 'session' => $m[1]]));

            return $this->decode();
        };
        $send(['articleId' => $baklawa, 'quantity' => 1, 'options' => []]);
        self::assertResponseStatusCodeSame(422);
        $placed = $send(['articleId' => $baklawa, 'quantity' => 1, 'options' => [['group' => 'Poids', 'choice' => '250 g']]]);
        self::assertResponseStatusCodeSame(201);
        self::assertSame([11_250, 'Baklawa (au kilo) · 250 g'], [$placed['total'], $placed['lines'][0]['label']]);
    }

    public function testNothingIsSoldOnceTheDayIsClosed(): void
    {
        $articles = $this->shop(BusinessType::TeaRoom, 'room');
        $tea = $articles['Thé aux pignons'];
        $this->api('PATCH', '/api/articles/'.$tea, ['salePrice' => 4_000]);
        $table = $this->api('PUT', '/api/tables', ['count' => 2, 'taxId' => '1234567/A/M/000'])['tables'][0];
        $line = ['articleId' => $tea, 'quantity' => 1];
        $cake = ['customerName' => 'Lina', 'description' => 'Fraisier', 'pickupAt' => (new \DateTimeImmutable('+2 days'))->format('Y-m-d').'T17:00', 'price' => 60_000];
        $ticket = $this->api('POST', '/api/till/sell', ['lines' => [$line], 'payment' => 'cash']);
        $order = $this->api('POST', '/api/cake-orders', $cake + ['deposit' => 10_000]);
        self::assertResponseStatusCodeSame(201);
        $before = new \DateTimeImmutable('-5 minutes');
        $this->api('POST', '/api/day/close');
        self::assertResponseIsSuccessful();

        foreach ([['POST', '/api/till/sell', ['lines' => [$line], 'payment' => 'cash']], ['POST', '/api/till/tickets/'.$ticket['id'].'/cancel', ['reason' => 'Erreur']],
            ['POST', '/api/orders', ['tableId' => $table['id'], 'lines' => [$line]]], ['POST', '/api/cake-orders', $cake + ['deposit' => 5_000]],
            ['POST', '/api/cake-orders/'.$order['id'].'/pay', ['payment' => 'cash']], ['PATCH', '/api/cake-orders/'.$order['id'], ['status' => 'cancelled', 'refund' => true]]] as [$method, $uri, $body]) {
            self::assertStringContainsString('clôturée', $this->api($method, $uri, $body)['errors'][0] ?? '', $uri);
            self::assertResponseStatusCodeSame(422);
        }
        // Rien n'est resté à moitié : la commande refusée n'existe pas, l'autre n'est pas annulée
        self::assertSame(['pending'], array_column($this->api('GET', '/api/cake-orders'), 'status'));
        // Une commande de gâteau sans argent reste possible, et une vente d'avant la clôture gardée sur l'appareil passe
        $this->api('POST', '/api/cake-orders', $cake);
        self::assertResponseStatusCodeSame(201);
        $this->api('POST', '/api/till/sell', ['lines' => [$line], 'payment' => 'cash', 'clientRef' => 'till-1', 'soldAt' => $before->format(\DATE_ATOM)]);
        self::assertResponseStatusCodeSame(201);
        // Le client voit la carte, sans pouvoir commander
        $this->client->request('GET', parse_url($table['url'], \PHP_URL_PATH));
        self::assertResponseIsSuccessful();
        self::assertStringNotContainsString('id="send"', (string) $this->client->getResponse()->getContent());

        $this->api('POST', '/api/day/reopen');
        $this->api('POST', '/api/till/sell', ['lines' => [$line], 'payment' => 'cash']);
        self::assertResponseStatusCodeSame(201);
    }
}
