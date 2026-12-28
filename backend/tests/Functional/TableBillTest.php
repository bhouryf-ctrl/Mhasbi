<?php

namespace App\Tests\Functional;

/** Addition par plats, client qui part avant les autres, nombre de clients d'une table. */
final class TableBillTest extends ApiTestCase
{
    /** @var array<string, int> */
    private array $articles;

    /** @var list<array<string, mixed>> */
    private array $tables;

    private function setUpRoom(): void
    {
        $this->loginAs($this->createCafe('Café des Arts'));
        $this->articles = array_column($this->api('GET', '/api/articles'), 'id', 'name');
        $this->api('PATCH', '/api/articles/'.$this->articles['Expresso'], ['salePrice' => 1_500]);
        $this->api('PATCH', '/api/articles/'.$this->articles['Cappuccino'], ['salePrice' => 3_000]);
        $this->api('PATCH', '/api/settings', ['salesMode' => 'room']);
        $this->tables = $this->api('PUT', '/api/tables', ['count' => 4])['tables'];
        self::assertResponseIsSuccessful();
    }

    /** @param array<string, int> $dishes */
    private function take(int $table, array $dishes, ?int $guests = null): array
    {
        $order = $this->api('POST', '/api/orders', ['tableId' => $this->tables[$table]['id'], 'guests' => $guests,
            'lines' => array_map(fn (string $n, int $q) => ['articleId' => $this->articles[$n], 'quantity' => $q], array_keys($dishes), $dishes)]);
        self::assertResponseStatusCodeSame(201);

        return $order;
    }

    private function pay(int $table, array $lines, int $amount, int $billTotal, string $method = 'cash'): array
    {
        return $this->api('POST', '/api/tables/'.$this->tables[$table]['id'].'/bill/dishes', ['lines' => $lines, 'payments' => [['method' => $method, 'amount' => $amount]], 'billTotal' => $billTotal]);
    }

    private function sale(): array
    {
        return array_values(array_filter($this->api('GET', '/api/closures'), static fn ($c) => 'Commandes à table' === $c['register']))[0];
    }

    public function testAWaiterCountsGuestsAndSplitsTheBill(): void
    {
        $this->setUpRoom();
        $created = $this->api('POST', '/api/accounts', ['email' => 'sami@example.test', 'name' => 'Sami', 'role' => 'employee']);
        $this->logout();
        $this->useToken($this->api('POST', '/api/login', ['email' => 'sami@example.test', 'password' => $created['temporaryPassword']])['token']);
        $this->api('PATCH', '/api/me', ['currentPassword' => $created['temporaryPassword'], 'newPassword' => $created['temporaryPassword'].'-personnel']);
        self::assertResponseIsSuccessful();
        $order = $this->take(0, ['Expresso' => 2]);
        self::assertSame(2, $this->api('PUT', '/api/tables/'.$this->tables[0]['id'].'/guests', ['guests' => 2])['guests']);
        self::assertSame(1_500, $this->pay(0, [['id' => $order['lines'][0]['id'], 'quantity' => 1]], 1_500, 3_000)['total']);
        self::assertResponseIsSuccessful();
    }

    public function testAGuestLeavesFirstThenTheOthersPayTheRest(): void
    {
        $this->setUpRoom();
        $stock = array_column($this->api('GET', '/api/products'), 'quantity', 'name');
        $order = $this->take(0, ['Cappuccino' => 2, 'Expresso' => 1], 3);
        $after = array_column($this->api('GET', '/api/products'), 'quantity', 'name');
        self::assertNotSame($stock, $after);
        [$cappuccino, $expresso] = array_column($order['lines'], 'id');

        // Un cappuccino sur deux, par carte : le reste demeure à payer
        $left = $this->pay(0, [['id' => $cappuccino, 'quantity' => 1]], 3_000, 7_500, 'card');
        self::assertResponseIsSuccessful();
        self::assertSame([4_500, 3_000, 3], [$left['total'], $left['paidTotal'], $left['guests']]);
        self::assertSame([[$order['ticketNumber'] + 1], [1, 1]], [array_column($left['paidOrders'], 'ticketNumber'), array_column($left['lines'], 'quantity')]);
        self::assertStringContainsString('Réglé à part', $left['orders'][0]['adjustments'][0]);
        $sale = $this->sale();
        self::assertSame([7_500, 3_000], [$sale['totalCollected'], $sale['cardAmount']]);

        // Second appui après une réponse perdue : rien n'est encaissé deux fois
        $this->pay(0, [['id' => $cappuccino, 'quantity' => 1]], 3_000, 7_500, 'card');
        self::assertResponseStatusCodeSame(422);
        self::assertSame(4_500, $this->api('GET', '/api/tables/'.$this->tables[0]['id'].'/bill')['total']);

        // Les autres paient tout le reste : la commande d'origine se règle, sans troisième ticket
        $end = $this->pay(0, [['id' => $cappuccino, 'quantity' => 1], ['id' => $expresso, 'quantity' => 1]], 4_500, 4_500);
        self::assertSame([0, [$order['ticketNumber']]], [$end['total'], array_column($end['paidOrders'], 'ticketNumber')]);
        $sale = $this->sale();
        self::assertSame([7_500, 4_500, 3_000], [$sale['totalCollected'], $sale['cashAmount'], $sale['cardAmount']]);
        // Couper l'addition ne sort rien de plus du stock
        self::assertSame($after, array_column($this->api('GET', '/api/products'), 'quantity', 'name'));

        // Trois clients, une seule tablée : la part réglée avant compte dans la moyenne, sans compter comme une commande de plus
        $report = $this->api('GET', '/api/analytics/servers?period=day');
        self::assertSame(['count' => 3, 'average' => 2_500, 'uncounted' => 0], $report['guests']);
        self::assertSame(1, $report['unassigned']['orders']);
        self::assertTrue($this->api('GET', '/api/fiscal/verify')['ok'] ?? true);
    }

    public function testDishesOfTwoOrdersAndWrongChoicesAreRefused(): void
    {
        $this->setUpRoom();
        $first = $this->take(0, ['Cappuccino' => 1]);
        $second = $this->take(0, ['Expresso' => 2]);
        $a = $first['lines'][0]['id'];
        $b = $second['lines'][0]['id'];
        foreach ([
            [[], 0],
            [[['id' => $a, 'quantity' => 0]], 0],
            [[['id' => $b, 'quantity' => 3]], 4_500],
            [[['id' => $b, 'quantity' => -1]], 0],
            [[['id' => 999_999, 'quantity' => 1]], 1_500],
            [[['id' => $a, 'quantity' => 1]], 2_000],
        ] as [$lines, $amount]) {
            $this->pay(0, $lines, $amount, 6_000);
            self::assertResponseStatusCodeSame(422);
        }
        self::assertSame(6_000, $this->api('GET', '/api/tables/'.$this->tables[0]['id'].'/bill')['total']);

        $left = $this->pay(0, [['id' => $a, 'quantity' => 1], ['id' => $b, 'quantity' => 1]], 4_500, 6_000);
        self::assertResponseIsSuccessful();
        self::assertSame([1_500, 2], [$left['total'], \count($left['paidOrders'])]);
    }

    public function testGuestsFollowTheTableAndAreCountedOnce(): void
    {
        $this->setUpRoom();
        $url = fn (int $i) => '/api/tables/'.$this->tables[$i]['id'].'/guests';
        $this->api('PUT', $url(0), ['guests' => 2]);
        self::assertResponseStatusCodeSame(422);

        $first = $this->take(0, ['Expresso' => 1], 2);
        $this->take(0, ['Expresso' => 1]);
        self::assertSame(2, $this->api('GET', '/api/tables/'.$this->tables[0]['id'].'/bill')['guests']);
        self::assertSame(4, $this->api('PUT', $url(0), ['guests' => 4])['guests']);
        $this->api('PUT', $url(0), ['guests' => 100]);
        self::assertResponseStatusCodeSame(422);

        // La commande qui porte le nombre est annulée : il reste compté
        $this->api('POST', '/api/orders/'.$first['id'].'/cancel', ['reason' => 'Erreur']);
        self::assertSame(4, $this->api('GET', '/api/tables/'.$this->tables[0]['id'].'/bill')['guests']);

        // Deux tables réunies : leurs clients s'additionnent, et se corrigent ensemble
        $this->take(1, ['Cappuccino' => 1], 1);
        self::assertSame(5, $this->api('POST', '/api/tables/'.$this->tables[0]['id'].'/move', ['toTableId' => $this->tables[1]['id']])['guests']);
        self::assertSame(3, $this->api('PUT', $url(1), ['guests' => 3])['guests']);
        self::assertNull($this->api('PUT', $url(1), ['guests' => null])['guests']);

        // Pas compté : hors de la moyenne, et signalé
        self::assertSame(['count' => 0, 'average' => null, 'uncounted' => 1], $this->api('GET', '/api/analytics/servers?period=day')['guests']);
    }

    public function testNewClientsAtTheSameTableAreAnotherSitting(): void
    {
        $this->setUpRoom();
        $first = $this->take(0, ['Expresso' => 1], 1);
        $this->api('POST', '/api/tables/'.$this->tables[0]['id'].'/bill', ['payments' => [['method' => 'cash', 'amount' => 1_500]]]);
        self::assertResponseIsSuccessful();
        $second = $this->take(0, ['Cappuccino' => 1]);
        self::assertNotSame($first['sitting'], $second['sitting']);
        self::assertNull($second['guests']);
    }
}
