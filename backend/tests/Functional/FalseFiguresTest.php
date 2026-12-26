<?php

namespace App\Tests\Functional;

/** Calculs qui donnaient un chiffre faux : tiroir de plusieurs services, ventes non vérifiées, facture incohérente… */
final class FalseFiguresTest extends ApiTestCase
{
    private \App\Entity\User $owner;

    /** @var array<string, int> */
    private array $articles;

    /** @var array<string, int> */
    private array $products;

    private int $supplierId;

    protected function setUp(): void
    {
        parent::setUp();
        $this->owner = $this->createCafe('Chez Justes');
        $this->loginAs($this->owner);
        $this->articles = array_column($this->api('GET', '/api/articles'), 'id', 'name');
        $this->products = array_column($this->api('GET', '/api/products'), 'id', 'name');
        $this->api('PATCH', '/api/articles/'.$this->articles['Expresso'], ['salePrice' => 1_000]);
        $this->supplierId = $this->api('POST', '/api/suppliers', ['name' => 'Torréfaction du Sud'])['id'];
    }

    private function sales(string $service, int $quantity, array $more = []): array
    {
        $closure = $this->api('POST', '/api/closures/count', ['register' => $service, 'lines' => [['articleId' => $this->articles['Expresso'], 'quantity' => $quantity]]] + $more);
        self::assertResponseStatusCodeSame(201);

        return $closure;
    }

    /** @return array<string, array<string, mixed>> */
    private function steps(): array
    {
        return array_column($this->api('GET', '/api/day/finish')['steps'], null, 'key');
    }

    private function cash(): int
    {
        return $this->api('GET', '/api/treasury')['balances']['cash'];
    }

    private function invoice(array $fields, int $quantity = 2, int $price = 32_000, ?int $total = null): array
    {
        $total ??= $quantity * $price;
        $invoice = $this->upload('/api/invoices');

        return $this->api('PUT', '/api/invoices/'.$invoice['id'], $fields + [
            'supplierId' => $this->supplierId, 'number' => uniqid('F-'), 'issuedOn' => date('Y-m-d'), 'totalExclTax' => $total, 'totalTax' => 0, 'stampDuty' => 0, 'totalInclTax' => $total,
            'lines' => [['designation' => 'Café 1 kg', 'quantity' => $quantity, 'unit' => 'u', 'unitPrice' => $price, 'total' => $total, 'productId' => $this->products['Café en grain'], 'conversion' => 1000]],
        ]);
    }

    private function stock(): int
    {
        return self::byName($this->api('GET', '/api/stock')['products'], 'Café en grain')['quantity'];
    }

    public function testOneDrawerForMorningAndEvening(): void
    {
        $this->api('PATCH', '/api/settings', ['salesMode' => 'count']);
        $this->api('PUT', '/api/treasury/opening', ['cash' => 0, 'bank' => 0, 'startsOn' => date('Y-m-d', strtotime('-2 days'))]);
        $before = $this->cash();
        $morning = $this->sales('Matin', 25);
        // Le matin seul ne termine pas les ventes de la journée
        $steps = $this->steps();
        self::assertSame([false, ['Soir'], 'Reste à compter : Soir.'], [$steps['count']['done'], $steps['count']['missing'], $steps['count']['detail']]);
        $evening = $this->sales('Soir', 30);
        $steps = $this->steps();
        self::assertTrue($steps['count']['done']);
        self::assertSame($evening['id'], $steps['cash']['closureId']);

        // Fond 50,000 + 55,000 de ventes : 102,000 dans le tiroir, il manque 3,000 (et non 22,000 en trop)
        $counted = $this->api('POST', '/api/closures/'.$evening['id'].'/cash-count', ['countedCash' => 102_000, 'openingFloat' => 50_000]);
        self::assertSame([55_000, -3_000, 25_000], [$counted['expectedCash'], $counted['cashGap'], $counted['sharedCash']]);
        $steps = $this->steps();
        self::assertSame([true, 'Écart de −3,000 DT.'], [$steps['cash']['done'], $steps['cash']['detail']]);
        // La trésorerie compte le tiroir une seule fois
        self::assertSame($before + 52_000, $this->cash());

        // Le tiroir est déjà compté : pas une deuxième fois sur le matin
        self::assertSame('Soir', $this->api('GET', '/api/closures/'.$morning['id'])['countedWith']);
        $this->api('POST', '/api/closures/'.$morning['id'].'/cash-count', ['countedCash' => 10_000]);
        self::assertResponseStatusCodeSame(422);

        // Le matin est corrigé (20 au lieu de 25) : l'attendu du tiroir suit
        $this->api('POST', '/api/closures/'.$morning['id'].'/reopen');
        $this->api('PUT', '/api/closures/'.$morning['id'], ['totalCollected' => 20_000, 'cashAmount' => 20_000, 'lines' => [['label' => 'Expresso', 'quantity' => 20, 'amount' => 20_000, 'articleId' => $this->articles['Expresso']]]]);
        $this->api('POST', '/api/closures/'.$morning['id'].'/validate');
        self::assertResponseIsSuccessful();
        self::assertSame(2_000, $this->api('GET', '/api/closures/'.$evening['id'])['cashGap']);
        self::assertSame($before + 52_000, $this->cash());

        // Comptage effacé : les deux services sont à compter de nouveau
        $this->api('POST', '/api/closures/'.$evening['id'].'/cash-count', ['countedCash' => null]);
        self::assertSame([null, 0], [$this->api('GET', '/api/closures/'.$morning['id'])['countedWith'], $this->api('GET', '/api/closures/'.$evening['id'])['sharedCash']]);
        self::assertFalse($this->steps()['cash']['done']);
    }

    public function testDrawersCountedAtEachServiceStaySeparate(): void
    {
        $this->api('PATCH', '/api/settings', ['salesMode' => 'count']);
        $this->sales('Matin', 25, ['countedCash' => 22_000]);
        $evening = $this->sales('Soir', 30, ['countedCash' => 34_000]);
        self::assertSame([0, 4_000], [$evening['sharedCash'], $evening['cashGap']]);
        // Les 4,000 en trop du soir n'effacent pas les 3,000 qui manquent le matin
        self::assertSame('Manque 3,000 DT, en trop 4,000 DT.', $this->steps()['cash']['detail']);
    }

    public function testDeletingTheMorningLowersTheExpectedCash(): void
    {
        $morning = $this->sales('Matin', 25);
        $evening = $this->sales('Soir', 30, ['countedCash' => 55_000]);
        self::assertSame([25_000, 0], [$evening['sharedCash'], $evening['cashGap']]);
        $this->api('DELETE', '/api/closures/'.$morning['id']);
        self::assertResponseStatusCodeSame(204);
        self::assertSame([0, 25_000], [$this->api('GET', '/api/closures/'.$evening['id'])['sharedCash'], $this->api('GET', '/api/closures/'.$evening['id'])['cashGap']]);
    }

    public function testWholeDayCountEndsTheSales(): void
    {
        $this->api('PATCH', '/api/settings', ['salesMode' => 'count']);
        $this->sales('Journée', 10);
        self::assertTrue($this->steps()['count']['done']);
    }

    public function testCardSalesAreNotExpectedInTheDrawer(): void
    {
        $closure = $this->sales('Soir', 30, ['cardAmount' => 12_000, 'countedCash' => 18_000]);
        self::assertSame([18_000, 12_000, 18_000, 0], [$closure['cashAmount'], $closure['cardAmount'], $closure['expectedCash'], $closure['cashGap']]);
        // La carte peut aussi être indiquée au moment de compter le tiroir
        $closure = $this->api('POST', '/api/closures/'.$closure['id'].'/cash-count', ['countedCash' => 18_000, 'cardAmount' => 10_000]);
        self::assertSame([20_000, -2_000], [$closure['expectedCash'], $closure['cashGap']]);
        $this->api('POST', '/api/closures/'.$closure['id'].'/cash-count', ['countedCash' => 18_000, 'cardAmount' => 31_000]);
        self::assertResponseStatusCodeSame(422);
    }

    public function testInconsistentOrFreeInvoiceNeedsAConfirmation(): void
    {
        // 2 × 32,000 ne font pas 50,000
        $invoice = $this->invoice([], total: 50_000);
        $refused = $this->api('POST', '/api/invoices/'.$invoice['id'].'/validate');
        self::assertResponseStatusCodeSame(422);
        self::assertStringContainsString('quantité × prix', $refused['errors'][0]);
        self::assertSame(0, $this->stock());
        // Café reçu à 0,000
        $free = $this->invoice([], price: 0);
        $refused = $this->api('POST', '/api/invoices/'.$free['id'].'/validate');
        self::assertResponseStatusCodeSame(422);
        self::assertStringContainsString('reçu à 0,000', $refused['errors'][0]);
        // Produit vraiment offert : le gérant confirme
        $this->api('POST', '/api/invoices/'.$free['id'].'/validate', ['confirm' => true]);
        self::assertResponseIsSuccessful();
        self::assertSame(2_000, $this->stock());
    }

    public function testEndOfServiceIsNotAnInventory(): void
    {
        $coffee = $this->products['Café en grain'];
        $this->api('POST', '/api/handover', ['service' => 'Matin', 'counts' => [['productId' => $coffee, 'remaining' => 900]]]);
        self::assertResponseIsSuccessful();
        self::assertNull($this->api('GET', '/api/stock')['lastInventory']);
        // Un inventaire sans aucun écart compte quand même
        $this->api('POST', '/api/inventory', ['date' => '2026-12-01', 'counts' => [['productId' => $coffee, 'counted' => 900]]]);
        self::assertSame('2026-12-01', $this->api('GET', '/api/stock')['lastInventory']);
    }

    public function testBreakageAloneIsRecorded(): void
    {
        $coffee = $this->products['Café en grain'];
        $this->api('POST', '/api/inventory', ['counts' => [['productId' => $coffee, 'counted' => 1_000]]]);
        $r = $this->api('POST', '/api/handover', ['service' => 'Matin', 'counts' => [['productId' => $coffee, 'broken' => 100]]]);
        self::assertResponseIsSuccessful();
        self::assertSame([100, null, 0], [$r['rows'][0]['broken'], $r['rows'][0]['remaining'], $r['rows'][0]['gap']]);
        self::assertSame(900, $this->stock());
        $this->api('POST', '/api/handover', ['service' => 'Soir', 'counts' => [['productId' => $coffee]]]);
        self::assertResponseStatusCodeSame(422);
    }

    public function testSalesRecordedAfterTheLeftoversDoNotLeaveTheStockTwice(): void
    {
        $coffee = $this->products['Café en grain'];
        $this->api('POST', '/api/inventory', ['date' => date('Y-m-d', strtotime('-1 day')), 'counts' => [['productId' => $coffee, 'counted' => 1_000]]]);
        // 10 expressos (14 g) vendus, 860 g restants comptés avant d'enregistrer les ventes
        $r = $this->api('POST', '/api/handover', ['service' => 'Soir', 'counts' => [['productId' => $coffee, 'remaining' => 860]]]);
        self::assertSame(-140, $r['rows'][0]['gap']);
        $closure = $this->sales('Soir', 10);
        self::assertSame(860, $this->stock());
        // Rouverte puis corrigée : le stock reste ce qui a été compté
        $this->api('POST', '/api/closures/'.$closure['id'].'/reopen');
        self::assertSame(860, $this->stock());
        $this->api('POST', '/api/closures/'.$closure['id'].'/validate');
        self::assertSame(860, $this->stock());
    }

    public function testCorrectingSalesAfterTheLeftoversKeepsTheCountedStock(): void
    {
        $coffee = $this->products['Café en grain'];
        $this->api('POST', '/api/inventory', ['date' => date('Y-m-d', strtotime('-1 day')), 'counts' => [['productId' => $coffee, 'counted' => 1_000]]]);
        $closure = $this->sales('Matin', 10);
        self::assertSame(860, $this->stock());
        $this->api('POST', '/api/handover', ['service' => 'Matin', 'counts' => [['productId' => $coffee, 'remaining' => 850]]]);
        // Les ventes du soir sortent normalement : le comptage du matin ne les contient pas
        $this->sales('Soir', 10);
        self::assertSame(710, $this->stock());
        $this->api('POST', '/api/closures/'.$closure['id'].'/reopen');
        self::assertSame(710, $this->stock());
        $this->api('POST', '/api/closures/'.$closure['id'].'/validate');
        self::assertSame(710, $this->stock());
    }

    public function testPaidTableStaysInPreparation(): void
    {
        $this->api('PATCH', '/api/settings', ['salesMode' => 'room']);
        $this->api('PUT', '/api/tables', ['count' => 2]);
        $table = $this->api('GET', '/api/tables')['tables'][0]['id'];
        $order = $this->api('POST', '/api/orders', ['tableId' => $table, 'lines' => [['articleId' => $this->articles['Expresso'], 'quantity' => 1]]]);
        $station = $this->api('GET', '/api/orders/kitchen')[0]['lines'][0]['station'];
        $this->api('POST', '/api/tables/'.$table.'/bill', ['payments' => [['method' => 'cash', 'amount' => 1_000]]]);
        self::assertResponseIsSuccessful();
        // Payée d'avance : la préparation la garde jusqu'à « C'est prêt », et l'addition ne revient pas
        self::assertSame([$order['id']], array_column($this->api('GET', '/api/orders/kitchen'), 'id'));
        self::assertSame(0, $this->api('GET', '/api/tables/'.$table.'/bill')['total']);
        $this->api('POST', '/api/orders/'.$order['id'].'/ready', ['station' => $station]);
        self::assertResponseIsSuccessful();
        self::assertSame([], $this->api('GET', '/api/orders/kitchen'));

        // Servie par le serveur : elle quitte la préparation
        $order = $this->api('POST', '/api/orders', ['tableId' => $table, 'lines' => [['articleId' => $this->articles['Expresso'], 'quantity' => 1]]]);
        $this->api('POST', '/api/orders/'.$order['id'].'/served', ['payment' => 'cash']);
        self::assertSame([], $this->api('GET', '/api/orders/kitchen'));
    }

    public function testDeliveredTableKeepsItsBillOpen(): void
    {
        $this->api('PATCH', '/api/settings', ['salesMode' => 'room']);
        $this->api('PUT', '/api/tables', ['count' => 2]);
        $table = $this->api('GET', '/api/tables')['tables'][0]['id'];
        $order = $this->api('POST', '/api/orders', ['tableId' => $table, 'lines' => [['articleId' => $this->articles['Expresso'], 'quantity' => 2]]]);
        $at = '/api/orders/'.$order['id'];
        // Un seul plat touché, puis retiré
        self::assertTrue($this->api('POST', $at.'/ready', ['line' => $order['lines'][0]['id']])['lines'][0]['ready']);
        self::assertFalse($this->api('POST', $at.'/ready', ['line' => $order['lines'][0]['id'], 'ready' => false])['lines'][0]['ready']);
        // Servie : plus rien à préparer, mais rien n'est payé et l'argent n'est pas attendu
        $served = $this->api('POST', $at.'/delivered');
        self::assertSame(['validated', false, true], [$served['status'], $served['paid'], null !== $served['servedAt']]);
        self::assertSame([], $this->api('GET', '/api/orders/kitchen'));
        self::assertSame(2_000, $this->api('GET', '/api/tables/'.$table.'/bill')['total']);
        self::assertNull($this->api('POST', $at.'/delivered', ['delivered' => false])['servedAt']);
        $this->api('POST', $at.'/ready', ['ready' => false]);
        // Payée avant d'être prête : elle reste à préparer puis à servir
        $this->api('POST', '/api/tables/'.$table.'/bill', ['payments' => [['method' => 'card', 'amount' => 2_000]]]);
        $kitchen = $this->api('GET', '/api/orders/kitchen');
        self::assertSame([true], array_column($kitchen, 'paid'));
        $ready = $this->api('POST', $at.'/ready');
        self::assertSame([true, null], [$ready['paid'], $ready['servedAt']]);
        $done = $this->api('POST', $at.'/delivered');
        self::assertSame(['served', 'card', true], [$done['status'], $done['paymentMethod'], null !== $done['servedAt']]);
        self::assertSame(0, $this->api('GET', '/api/tables/'.$table.'/bill')['total']);
        // Lieu inconnu, commande annulée : refusés
        $this->api('POST', $at.'/ready', ['station' => 'toit']);
        self::assertResponseStatusCodeSame(422);
        $this->api('POST', $at.'/cancel', ['reason' => 'Erreur']);
        $this->api('POST', $at.'/delivered');
        self::assertResponseStatusCodeSame(422);
    }

    public function testDebtAndGapsCoverEveryDocument(): void
    {
        // Sans échéance écrite, une facture de plus de 30 jours est en retard, comme dans l'échéancier
        $old = $this->invoice(['issuedOn' => date('Y-m-d', strtotime('-40 days'))]);
        $old = $this->api('POST', '/api/invoices/'.$old['id'].'/validate');
        self::assertResponseIsSuccessful();
        self::assertTrue($old['overdue']);
        $this->api('POST', '/api/invoices/'.$this->invoice([], price: 10_000)['id'].'/validate');
        self::assertCount(2, $this->api('GET', '/api/invoices?supplier='.$this->supplierId));
        $b = $this->api('GET', '/api/suppliers/balances');
        self::assertSame([[$this->supplierId, 84_000, 84_000, 64_000]], array_map(static fn ($r) => [$r['supplierId'], $r['bought'], $r['due'], $r['overdue']], $b));

        $this->sales('Matin', 25, ['countedCash' => 22_000]);
        $this->sales('Soir', 30, ['countedCash' => 34_000]);
        $t = $this->api('GET', '/api/documents/totals');
        self::assertSame([84_000, 2, 64_000, 1, 3_000, 4_000, 2], [$t['unpaid'], $t['unpaidCount'], $t['overdue'], $t['overdueCount'], $t['cashMissing'], $t['cashSurplus'], $t['gapCount']]);
        // Un autre établissement ne voit rien de tout cela
        $this->loginAs($this->createCafe('Voisin'));
        self::assertSame([[], 0], [$this->api('GET', '/api/suppliers/balances'), $this->api('GET', '/api/documents/totals')['unpaid']]);
    }
}
