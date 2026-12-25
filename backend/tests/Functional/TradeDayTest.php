<?php

namespace App\Tests\Functional;

use App\Entity\User;

/** Défauts trouvés en vivant une journée de chaque métier (restaurant, client, café, boulangerie, boutique). */
final class TradeDayTest extends ApiTestCase
{
    private User $owner;

    /** @var array<string, int> */
    private array $articles;

    private string $path;

    private function open(?string $mode): void
    {
        $this->owner = $this->createCafe('Chez Métier');
        $this->loginAs($this->owner);
        $this->articles = array_column($this->api('GET', '/api/articles'), 'id', 'name');
        $this->api('PATCH', '/api/articles/'.$this->articles['Expresso'], ['salePrice' => 2_000, 'vatRate' => 7]);
        $this->api('PATCH', '/api/articles/'.$this->articles['Cappuccino'], ['salePrice' => 4_000, 'vatRate' => 19]);
        $tables = $this->api('PUT', '/api/tables', ['count' => 2]);
        $this->path = parse_url($tables['tables'][0]['url'], \PHP_URL_PATH);
        if (null !== $mode) {
            $this->api('PATCH', '/api/settings', ['salesMode' => $mode]);
        }
    }

    private function table(): int
    {
        return $this->api('GET', '/api/tables')['tables'][0]['id'];
    }

    private function take(string $article, int $quantity = 1): array
    {
        $order = $this->api('POST', '/api/orders', ['tableId' => $this->table(), 'lines' => [['articleId' => $this->articles[$article], 'quantity' => $quantity]]]);
        self::assertResponseIsSuccessful();

        return $order;
    }

    private function closure(string $register): ?array
    {
        return array_values(array_filter($this->api('GET', '/api/closures'), static fn ($c) => $register === $c['register']))[0] ?? null;
    }

    private function guest(array $body, ?string $session = null): array
    {
        $this->logout();
        if (null === $session) {
            $this->client->request('GET', $this->path);
            preg_match('/const session = "([^"]+)"/', (string) $this->client->getResponse()->getContent(), $m);
            $session = $m[1];
        }
        $this->client->request('POST', $this->path.'/orders', server: ['CONTENT_TYPE' => 'application/json'], content: json_encode($body + ['session' => $session]));

        return $this->decode();
    }

    public function testServedAndPaidOrderNeverComesBackOnTheBill(): void
    {
        $this->open('room');
        $first = $this->take('Cappuccino');
        self::assertTrue($this->api('POST', '/api/orders/'.$first['id'].'/served', ['payment' => 'cash'])['paid']);
        self::assertSame(0, $this->api('GET', '/api/tables/'.$this->table().'/bill')['total']);
        // Client suivant : seulement ce qu'il a pris, et une seule vente au journal pour chacun
        $this->take('Expresso');
        self::assertSame(2_000, $this->api('GET', '/api/tables/'.$this->table().'/bill')['total']);
        $this->api('POST', '/api/tables/'.$this->table().'/bill', ['payments' => [['method' => 'cash', 'amount' => 2_000]]]);
        self::assertResponseIsSuccessful();
        self::assertSame([6_000, 2], [$this->api('GET', '/api/fiscal')['current']['sales'], $this->api('GET', '/api/fiscal')['current']['salesCount']]);
    }

    public function testRoomDrawerIsCountedWithoutCounterSaleThenOnTheTill(): void
    {
        $this->open('room');
        $order = $this->take('Cappuccino');
        $this->api('POST', '/api/orders/'.$order['id'].'/served', ['payment' => 'cash']);
        $cash = self::byName($this->api('GET', '/api/day/finish')['steps'], 'cash', 'key');
        $counted = $this->api('POST', '/api/closures/'.$cash['closureId'].'/cash-count', ['countedCash' => 54_000, 'openingFloat' => 50_000, 'outs' => []]);
        self::assertResponseIsSuccessful();
        self::assertSame(0, $counted['cashGap']);
        self::assertTrue(self::byName($this->api('GET', '/api/day/finish')['steps'], 'cash', 'key')['done']);
        // Une vente au comptoir ensuite : le tiroir se recompte sur la caisse, une seule fois
        $this->api('POST', '/api/till/sell', ['lines' => [['articleId' => $this->articles['Expresso'], 'quantity' => 1]], 'payment' => 'cash']);
        $this->api('POST', '/api/closures/'.$cash['closureId'].'/cash-count', ['countedCash' => 56_000]);
        self::assertResponseStatusCodeSame(422);
        $till = $this->api('POST', '/api/closures/'.$this->closure('Caisse')['id'].'/cash-count', ['countedCash' => 56_000, 'openingFloat' => 50_000]);
        self::assertSame(0, $till['cashGap']);
        self::assertNull($this->closure('Commandes à table')['countedCash']);
    }

    public function testPartnerDiscountIsOnTrackingBillTicketAndJournal(): void
    {
        $this->open(null);
        $this->api('POST', '/api/partners', ['name' => 'Orange', 'code' => 'ORANGE20', 'discountType' => 'percent', 'discountValue' => 20, 'scope' => 'articles', 'scopeItems' => [$this->articles['Cappuccino']]]);
        $body = ['lines' => [['articleId' => $this->articles['Cappuccino'], 'quantity' => 2], ['articleId' => $this->articles['Expresso'], 'quantity' => 1]], 'partner' => 'ORANGE20'];
        $sent = $this->guest($body);
        self::assertSame([10_000, 1_600, 8_400], [$sent['subtotal'], $sent['discount'], $sent['total']]);

        $this->loginAs($this->owner);
        $order = $this->api('GET', '/api/orders?status=pending')[0];
        $this->api('POST', '/api/orders/'.$order['id'].'/validate');
        // Pas encore réglée : aucune espèce attendue
        self::assertSame(0, $this->closure('Commandes à table')['expectedCash']);
        $bill = $this->api('GET', '/api/tables/'.$this->table().'/bill');
        self::assertSame([1_600, 8_400], [$bill['discount'], $bill['total']]);
        // Partagée carte et espèces, au prix remisé
        $this->api('POST', '/api/tables/'.$this->table().'/bill', ['payments' => [['method' => 'card', 'amount' => 5_000], ['method' => 'cash', 'amount' => 3_400]]]);
        self::assertResponseIsSuccessful();
        $sale = $this->closure('Commandes à table');
        self::assertSame([10_000, 5_000, 3_400, 8_400], [$sale['totalCollected'], $sale['cardAmount'], $sale['expectedCash'], $sale['netCollected']]);
        $z = $this->api('GET', '/api/fiscal')['current'];
        self::assertEquals([8_400, ['card' => 5_000, 'cash' => 3_400]], [$z['net'], $z['methods']]);
        self::assertSame([7 => 2_000, 19 => 6_400], array_column(array_map(static fn ($v) => [$v['rate'], $v['base'] + $v['tax']], $z['vat']), 1, 0));
        $this->rawGet('/api/orders/'.$order['id'].'/ticket');
        $ticket = (string) $this->client->getResponse()->getContent();
        self::assertStringContainsString('Remise partenaire', $ticket);
        self::assertStringContainsString('8,400 DT', $ticket);
        // Annulée : le journal retombe à zéro
        $this->api('POST', '/api/orders/'.$order['id'].'/cancel', ['reason' => 'Erreur']);
        self::assertSame(0, $this->api('GET', '/api/fiscal')['current']['net']);
    }

    public function testMonthlyPartnerPaysNothingAtTheTable(): void
    {
        $this->open(null);
        $this->api('POST', '/api/partners', ['name' => 'Banque', 'code' => 'BANQUE', 'discountType' => 'percent', 'discountValue' => 10, 'payment' => 'monthly']);
        $sent = $this->guest(['lines' => [['articleId' => $this->articles['Cappuccino'], 'quantity' => 1]], 'partner' => 'BANQUE']);
        self::assertSame([true, 0], [$sent['partnerBilled'], $sent['total']]);
        $this->loginAs($this->owner);
        $this->api('POST', '/api/orders/'.$this->api('GET', '/api/orders?status=pending')[0]['id'].'/validate');
        $bill = $this->api('GET', '/api/tables/'.$this->table().'/bill');
        self::assertSame([400, 3_600, 0], [$bill['discount'], $bill['partnerBilled'], $bill['total']]);
        $this->api('POST', '/api/tables/'.$this->table().'/bill', ['payments' => [['method' => 'cash', 'amount' => 0]]]);
        self::assertResponseIsSuccessful();
        self::assertSame([4_000, 0], [$this->closure('Commandes à table')['totalCollected'], $this->closure('Commandes à table')['expectedCash']]);
        self::assertSame(['partner' => 3_600], $this->api('GET', '/api/fiscal')['current']['methods']);
    }

    public function testGuestOrderSentTwiceIsOneOrder(): void
    {
        $this->open(null);
        $body = ['lines' => [['articleId' => $this->articles['Expresso'], 'quantity' => 1]], 'clientRef' => 'menu-abc'];
        $first = $this->guest($body);
        $second = $this->guest($body);
        self::assertSame($first['tracking'], $second['tracking']);
        self::assertNotSame($first['tracking'], $this->guest(['clientRef' => 'menu-def'] + $body)['tracking']);
        $this->loginAs($this->owner);
        self::assertCount(2, $this->api('GET', '/api/orders?status=pending'));
    }

    public function testCountedDrawerLeavesTheFloatOut(): void
    {
        $this->open('count');
        $this->api('PATCH', '/api/settings', ['salesCountEnabled' => true]);
        $r = $this->api('POST', '/api/closures/count', ['register' => 'Matin', 'lines' => [['articleId' => $this->articles['Cappuccino'], 'quantity' => 10]], 'countedCash' => 85_000, 'openingFloat' => 50_000]);
        self::assertResponseStatusCodeSame(201);
        self::assertSame([50_000, -5_000], [$r['openingFloat'], $r['cashGap']]);
    }

    public function testCakeDepositAndBalanceGoThroughTheTill(): void
    {
        $this->open('register');
        // Articles de production visibles sans les commandes à table
        self::assertContains('Expresso', array_column($this->api('GET', '/api/production/articles'), 'name'));
        $cake = $this->api('POST', '/api/cake-orders', ['customerName' => 'Leila', 'description' => 'Fraisier', 'pickupAt' => (new \DateTimeImmutable('tomorrow'))->format('Y-m-d').'T17:00', 'price' => 60_000, 'vatRate' => 19, 'deposit' => 20_000, 'payment' => 'cash']);
        self::assertResponseStatusCodeSame(201);
        self::assertSame([20_000, 40_000], [$cake['deposit'], $cake['balance']]);
        self::assertSame(20_000, $this->closure('Caisse')['expectedCash']);
        // Le montant ne se change plus à la main
        $this->api('PATCH', '/api/cake-orders/'.$cake['id'], ['deposit' => 30_000]);
        self::assertResponseStatusCodeSame(422);
        $this->api('POST', '/api/cake-orders/'.$cake['id'].'/pay', ['amount' => 50_000, 'payment' => 'card']);
        self::assertResponseStatusCodeSame(422);
        foreach ([1, 2] as $_) {
            $paid = $this->api('POST', '/api/cake-orders/'.$cake['id'].'/pay', ['amount' => 40_000, 'payment' => 'card', 'clientRef' => 'cake-1']);
            self::assertSame([60_000, 0], [$paid['deposit'], $paid['balance']]);
        }
        $sale = $this->closure('Caisse');
        self::assertSame([60_000, 40_000, 20_000], [$sale['totalCollected'], $sale['cardAmount'], $sale['expectedCash']]);
        $z = $this->api('GET', '/api/fiscal')['current'];
        self::assertSame([60_000, 19], [$z['net'], $z['vat'][0]['rate']]);
        // Les gâteaux ne remplissent pas la carte : un seul article, caché, sans nom de client
        $names = array_values(array_filter(array_column($this->api('GET', '/api/articles'), 'name'), static fn ($n) => str_contains(mb_strtolower($n), 'gâteau')));
        self::assertSame(['Gâteaux sur commande (TVA 19 %)'], $names);
        // Annulée, argent rendu : les tickets sont annulés
        $cancelled = $this->api('PATCH', '/api/cake-orders/'.$cake['id'], ['status' => 'cancelled', 'refund' => true]);
        self::assertSame(0, $cancelled['deposit']);
        self::assertSame(0, $this->api('GET', '/api/fiscal')['current']['net']);
    }

    public function testShopArticleTakesItsStockOut(): void
    {
        $this->open('register');
        $shirt = $this->api('POST', '/api/articles', ['name' => 'Chemise lin', 'salePrice' => 89_000, 'vatRate' => 19, 'stock' => ['quantity' => 12, 'unitCost' => 45_000]]);
        self::assertResponseStatusCodeSame(201);
        $product = self::byName($this->api('GET', '/api/products'), 'Chemise lin');
        self::assertSame([12, 540_000], [$product['quantity'], (int) $product['value']]);
        $this->api('POST', '/api/till/sell', ['lines' => [['articleId' => $shirt['id'], 'quantity' => 2]], 'payment' => 'cash']);
        self::assertSame(10, self::byName($this->api('GET', '/api/products'), 'Chemise lin')['quantity']);
        // Enregistrer de nouveau l'article ne double rien ; un autre stock de départ est refusé
        $this->api('PATCH', '/api/articles/'.$shirt['id'], ['stock' => []]);
        self::assertResponseIsSuccessful();
        $this->api('PATCH', '/api/articles/'.$shirt['id'], ['stock' => ['quantity' => 50]]);
        self::assertResponseStatusCodeSame(422);
        // Au poids : la vente retire des grammes
        $nuts = $this->api('POST', '/api/articles', ['name' => 'Amandes', 'salePrice' => 40_000, 'soldByWeight' => true, 'stock' => ['quantity' => 5_000, 'unitCost' => 28_000]]);
        $this->api('POST', '/api/till/sell', ['lines' => [['articleId' => $nuts['id'], 'grams' => 250]], 'payment' => 'cash']);
        $product = self::byName($this->api('GET', '/api/products'), 'Amandes');
        self::assertSame([4_750, 133_000], [$product['quantity'], (int) $product['value']]);
        // Suivi arrêté
        self::assertSame([], $this->api('PATCH', '/api/articles/'.$shirt['id'], ['stock' => null])['recipe']);
    }
}
