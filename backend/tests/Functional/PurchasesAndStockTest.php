<?php

namespace App\Tests\Functional;

use Doctrine\ORM\EntityManagerInterface;

/** Annulations tracées, paiement d'une facture en plusieurs fois, commandes envoyées puis reçues, liste « à commander » unique. */
final class PurchasesAndStockTest extends ApiTestCase
{
    private \App\Entity\User $owner;

    private int $coffee;

    private int $supplierId;

    protected function setUp(): void
    {
        parent::setUp();
        $this->owner = $this->createCafe('Chez Achats');
        $this->loginAs($this->owner);
        $this->coffee = array_column($this->api('GET', '/api/products'), 'id', 'name')['Café en grain'];
        $this->supplierId = $this->api('POST', '/api/suppliers', ['name' => 'Torréfaction du Sud', 'phone' => '+216 71 000 000'])['id'];
        $this->api('PUT', '/api/treasury/opening', ['cash' => 0, 'bank' => 0, 'startsOn' => date('Y-m-d', strtotime('-2 days'))]);
    }

    /** Facture de 2 kg de café à 32,000 DT le kilo, validée */
    private function invoice(array $extra = [], array $line = []): array
    {
        $id = $this->api('POST', '/api/invoices/manual', array_intersect_key($extra, ['orderId' => 1]))['id'];
        self::assertResponseStatusCodeSame(201);
        $this->api('PUT', '/api/invoices/'.$id, array_diff_key($extra, ['orderId' => 1]) + [
            'supplierId' => $this->supplierId, 'number' => uniqid('F-'), 'issuedOn' => date('Y-m-d'), 'totalExclTax' => 64_000, 'totalTax' => 0, 'stampDuty' => 0, 'totalInclTax' => 64_000,
            'lines' => [$line + ['designation' => 'Café 1 kg', 'quantity' => 2, 'unit' => 'u', 'unitPrice' => 32_000, 'total' => 64_000, 'productId' => $this->coffee, 'conversion' => 1000]],
        ]);
        self::assertResponseIsSuccessful();
        $invoice = $this->api('POST', '/api/invoices/'.$id.'/validate');
        self::assertResponseIsSuccessful();

        return $invoice;
    }

    private function product(): array
    {
        return self::byName($this->api('GET', '/api/stock')['products'], 'Café en grain');
    }

    /** @return array{0: int, 1: int} caisse et banque */
    private function money(): array
    {
        $b = $this->api('GET', '/api/treasury')['balances'];

        return [$b['cash'], $b['bank']];
    }

    private function due(): int
    {
        return array_sum(array_column($this->api('GET', '/api/treasury?days=60')['schedule'], 'amount'));
    }

    public function testCancellingALossKeepsBothMovements(): void
    {
        $this->invoice();
        $before = $this->product();
        $loss = $this->api('POST', '/api/stock/'.$this->coffee.'/losses', ['quantity' => 500, 'reason' => 'Renversé']);
        $stock = $this->api('GET', '/api/stock');
        self::assertSame([16_000, [$loss['id']]], [$stock['monthLosses'], array_column($stock['dayLosses'], 'id')]);

        $this->api('POST', '/api/stock/movements/'.$loss['id'].'/cancel');
        self::assertResponseStatusCodeSame(201);
        $stock = $this->api('GET', '/api/stock');
        self::assertSame([0, []], [$stock['monthLosses'], $stock['dayLosses']]);
        self::assertSame([$before['quantity'], $before['value']], [$this->product()['quantity'], $this->product()['value']]);
        // L'historique garde la perte et son annulation
        $history = array_slice($this->api('GET', '/api/stock/'.$this->coffee.'/movements')['movements'], 0, 2);
        self::assertSame([[500, true, true], [-500, true, false]], array_map(static fn ($m) => [$m['quantity'], $m['cancelled'], $m['reversal']], $history));

        // Une seule fois
        $this->api('POST', '/api/stock/movements/'.$loss['id'].'/cancel');
        self::assertResponseStatusCodeSame(422);
        // Une entrée de facture ne s'annule pas par ici
        $purchase = array_values(array_filter($this->api('GET', '/api/stock/'.$this->coffee.'/movements')['movements'], static fn ($m) => 'purchase' === $m['type']))[0];
        $this->api('POST', '/api/stock/movements/'.$purchase['id'].'/cancel');
        self::assertResponseStatusCodeSame(422);
        // Un autre établissement ne peut rien annuler ici
        $other = $this->api('POST', '/api/stock/'.$this->coffee.'/losses', ['quantity' => 100, 'reason' => 'Cassé'])['id'];
        $this->loginAs($this->createCafe('Voisin'));
        $this->api('POST', '/api/stock/movements/'.$other.'/cancel');
        self::assertResponseStatusCodeSame(404);
    }

    public function testCancellingAnInventoryRestoresTheStock(): void
    {
        $this->invoice();
        $start = $this->product();
        $inventory = $this->api('POST', '/api/inventory', ['counts' => [['productId' => $this->coffee, 'counted' => $start['quantity'] - 300]]]);
        self::assertSame($start['quantity'] - 300, $this->product()['quantity']);
        self::assertSame(date('Y-m-d'), $this->api('GET', '/api/stock')['lastInventory']);

        self::assertSame(1, $this->api('POST', '/api/inventory/'.$inventory['batch'].'/cancel')['cancelled']);
        self::assertSame([$start['quantity'], $start['value']], [$this->product()['quantity'], $this->product()['value']]);
        self::assertNull($this->api('GET', '/api/stock')['lastInventory']);
        $this->api('POST', '/api/inventory/'.$inventory['batch'].'/cancel');
        self::assertResponseStatusCodeSame(422);
    }

    public function testNothingIsCancelledOnceTheProductWasCountedAgain(): void
    {
        $this->invoice();
        $loss = $this->api('POST', '/api/stock/'.$this->coffee.'/losses', ['quantity' => 500, 'reason' => 'Renversé']);
        $first = $this->api('POST', '/api/inventory', ['counts' => [['productId' => $this->coffee, 'counted' => 1_000]]]);
        $second = $this->api('POST', '/api/inventory', ['counts' => [['productId' => $this->coffee, 'counted' => 900]]]);
        static::getContainer()->get(EntityManagerInterface::class)->getConnection()
            ->executeStatement("UPDATE stock_count SET created_at = created_at + INTERVAL '1 minute' WHERE batch = ?", [$second['batch']]);
        $this->api('POST', '/api/stock/movements/'.$loss['id'].'/cancel');
        self::assertResponseStatusCodeSame(422);
        $this->api('POST', '/api/inventory/'.$first['batch'].'/cancel');
        self::assertResponseStatusCodeSame(422);
        self::assertSame(900, $this->product()['quantity']);
    }

    public function testPartialPaymentsFollowTheMoneyReallyPaid(): void
    {
        $id = $this->invoice()['id'];
        self::assertSame(64_000, $this->due());
        self::assertSame([$id], array_column($this->api('GET', '/api/invoices?unpaid=1'), 'id'));
        $paid = $this->api('POST', '/api/invoices/'.$id.'/payment', ['paymentMethod' => 'cheque', 'amount' => 20_000]);
        self::assertResponseIsSuccessful();
        self::assertSame([20_000, 44_000, null], [$paid['paidAmount'], $paid['remaining'], $paid['paidOn']]);
        self::assertSame([[0, -20_000], 44_000], [$this->money(), $this->due()]);
        self::assertSame(44_000, $this->api('GET', '/api/suppliers/balances')[0]['due']);
        self::assertSame(44_000, $this->api('GET', '/api/documents/totals')['unpaid']);
        self::assertSame([-44_000, -20_000], $this->ledger());

        // Jamais plus que ce qui reste
        $this->api('POST', '/api/invoices/'.$id.'/payment', ['paymentMethod' => 'cash', 'amount' => 50_000]);
        self::assertResponseStatusCodeSame(422);
        $this->api('POST', '/api/invoices/'.$id.'/payment', ['paymentMethod' => 'cash', 'amount' => 0]);
        self::assertResponseStatusCodeSame(422);

        // Le reste en espèces : la facture est réglée
        $paid = $this->api('POST', '/api/invoices/'.$id.'/payment', ['paymentMethod' => 'cash', 'amount' => 44_000]);
        self::assertSame([0, date('Y-m-d')], [$paid['remaining'], $paid['paidOn']]);
        self::assertSame([[-44_000, -20_000], 0], [$this->money(), $this->due()]);
        self::assertSame([], $this->api('GET', '/api/invoices?unpaid=1'));
        self::assertSame([0, -20_000], $this->ledger());

        // Le dernier paiement annulé : le premier reste
        $paid = $this->api('DELETE', '/api/invoices/'.$id.'/payments/'.$paid['payments'][1]['id']);
        self::assertSame([44_000, null, 1], [$paid['remaining'], $paid['paidOn'], \count($paid['payments'])]);
        self::assertSame([[0, -20_000], 44_000], [$this->money(), $this->due()]);

        // Remise à payer en entier
        $this->api('POST', '/api/invoices/'.$id.'/payment', ['paid' => false]);
        self::assertSame([[0, 0], 64_000], [$this->money(), $this->due()]);

        $this->loginAs($this->createCafe('Voisin'));
        $this->api('POST', '/api/invoices/'.$id.'/payment', ['paymentMethod' => 'cash', 'amount' => 1_000]);
        self::assertResponseStatusCodeSame(404);
    }

    /** @return array{0: int, 1: int} soldes des comptes 401 et 532 */
    private function ledger(): array
    {
        $by = array_column($this->api('GET', '/api/accounting/ledger?from='.date('Y-m').'&to='.date('Y-m'))['balance'], 'balance', 'account');
        self::assertResponseIsSuccessful();

        return [$by['401'] ?? 0, $by['532'] ?? 0];
    }

    public function testCorrectingAPaidInvoiceKeepsItsPayments(): void
    {
        $id = $this->invoice()['id'];
        $this->api('POST', '/api/invoices/'.$id.'/payment', ['paymentMethod' => 'transfer', 'amount' => 64_000]);
        $this->api('POST', '/api/invoices/'.$id.'/reopen');
        // Total plus bas que ce qui a été payé : refusé
        $this->api('PUT', '/api/invoices/'.$id, ['totalExclTax' => 32_000, 'totalInclTax' => 32_000, 'lines' => [['designation' => 'Café 1 kg', 'quantity' => 1, 'unitPrice' => 32_000, 'total' => 32_000, 'productId' => $this->coffee, 'conversion' => 1000]]]);
        $this->api('POST', '/api/invoices/'.$id.'/validate');
        self::assertResponseStatusCodeSame(422);
        // Total plus haut : la différence reste due
        $this->api('PUT', '/api/invoices/'.$id, ['totalExclTax' => 96_000, 'totalInclTax' => 96_000, 'lines' => [['designation' => 'Café 1 kg', 'quantity' => 3, 'unitPrice' => 32_000, 'total' => 96_000, 'productId' => $this->coffee, 'conversion' => 1000]]]);
        $fixed = $this->api('POST', '/api/invoices/'.$id.'/validate');
        self::assertSame([64_000, 32_000, null], [$fixed['paidAmount'], $fixed['remaining'], $fixed['paidOn']]);
        self::assertSame([0, -64_000], $this->money());
    }

    public function testInvoicePaidFromTheDrawerKeepsTheCashGapRight(): void
    {
        $this->api('PATCH', '/api/settings', ['salesMode' => 'count']);
        $expresso = array_column($this->api('GET', '/api/articles'), 'id', 'name')['Expresso'];
        $this->api('PATCH', '/api/articles/'.$expresso, ['salePrice' => 1_000]);
        $id = $this->invoice()['id'];
        self::assertSame(['open' => true, 'available' => null], $this->api('GET', '/api/invoices/drawer'));
        $sale = $this->api('POST', '/api/closures/count', ['register' => 'Matin', 'lines' => [['articleId' => $expresso, 'quantity' => 40]]]);
        self::assertSame(['open' => true, 'available' => 40_000], $this->api('GET', '/api/invoices/drawer'));
        $this->api('POST', '/api/invoices/'.$id.'/payment', ['paymentMethod' => 'cash', 'amount' => 41_000, 'fromDrawer' => true]);
        self::assertResponseStatusCodeSame(422);
        $paid = $this->api('POST', '/api/invoices/'.$id.'/payment', ['paymentMethod' => 'cash', 'amount' => 15_000, 'fromDrawer' => true]);
        self::assertSame(25_000, $this->api('GET', '/api/invoices/drawer')['available']);

        // 25,000 restent dans le tiroir : aucun écart, et la trésorerie ne compte la sortie qu'une fois
        $counted = $this->api('POST', '/api/closures/'.$sale['id'].'/cash-count', ['countedCash' => 25_000]);
        self::assertSame([0, 15_000, 0], [$counted['cashGap'], $counted['dayOuts'], $counted['drawerOuts']]);
        self::assertSame([25_000, 0], $this->money());
        self::assertFalse($this->api('GET', '/api/invoices/drawer')['open']);

        // Paiement annulé : l'argent n'était donc pas sorti, il manque dans le tiroir
        $this->api('DELETE', '/api/invoices/'.$id.'/payments/'.$paid['payments'][0]['id']);
        self::assertSame(-15_000, $this->api('GET', '/api/closures/'.$sale['id'])['cashGap']);
    }

    public function testInvoiceCashOutsideTheDrawerDoesNotTouchIt(): void
    {
        $this->api('PATCH', '/api/settings', ['salesMode' => 'count']);
        $expresso = array_column($this->api('GET', '/api/articles'), 'id', 'name')['Expresso'];
        $this->api('PATCH', '/api/articles/'.$expresso, ['salePrice' => 1_000]);
        $sale = $this->api('POST', '/api/closures/count', ['register' => 'Matin', 'lines' => [['articleId' => $expresso, 'quantity' => 100]]]);
        $first = $this->invoice()['id'];
        // Payée en entier, dont une partie seulement avec l'argent du tiroir
        $this->api('POST', '/api/invoices/'.$first.'/payment', ['paymentMethod' => 'cash', 'amount' => 50_000, 'fromDrawer' => false]);
        $this->api('POST', '/api/invoices/'.$first.'/payment', ['paymentMethod' => 'cash', 'amount' => 14_000, 'fromDrawer' => true]);
        self::assertSame(86_000, $this->api('GET', '/api/invoices/drawer')['available']);
        self::assertSame(86_000, $this->api('GET', '/api/day/finish')['drawers'][0]['expected']);
        $counted = $this->api('POST', '/api/closures/'.$sale['id'].'/cash-count', ['countedCash' => 86_000]);
        self::assertSame([0, 14_000], [$counted['cashGap'], $counted['dayOuts']]);
    }

    public function testSameListInStockAndInPurchaseOrder(): void
    {
        $this->invoice();
        $this->api('PATCH', '/api/products/'.$this->coffee, ['minThreshold' => 3_000]);
        $toOrder = fn () => array_column(array_filter($this->api('GET', '/api/stock')['products'], static fn ($p) => $p['toOrder']), 'name');
        $proposed = fn () => array_column(array_filter(array_merge([], ...array_column($this->api('GET', '/api/purchase-order'), 'lines')), static fn ($l) => $l['toOrder']), 'product');
        self::assertContains('Café en grain', $toOrder());
        self::assertEqualsCanonicalizing($toOrder(), $proposed());

        $order = $this->api('POST', '/api/purchase-orders', ['supplierId' => $this->supplierId, 'lines' => [['productId' => $this->coffee, 'quantity' => 4_000, 'packs' => 4, 'designation' => 'Café 1 kg', 'unitPrice' => 32_000]]]);
        self::assertResponseStatusCodeSame(201);
        self::assertSame([4_000, false], [$this->product()['ordered'], $this->product()['toOrder']]);
        self::assertNotContains('Café en grain', $toOrder());
        self::assertEqualsCanonicalizing($toOrder(), $proposed());
        self::assertNotContains('Café en grain', array_column($this->api('GET', '/api/alerts')['lowStock'], 'name'));

        // Annulée : de nouveau à commander
        $this->api('POST', '/api/purchase-orders/'.$order['id'].'/cancel');
        self::assertContains('Café en grain', $toOrder());
        $this->api('POST', '/api/purchase-orders/'.$order['id'].'/cancel');
        self::assertResponseStatusCodeSame(422);
        $this->api('POST', '/api/purchase-orders', ['supplierId' => $this->supplierId, 'lines' => []]);
        self::assertResponseStatusCodeSame(422);
    }

    public function testOrderIsReceivedWithItsInvoice(): void
    {
        $order = $this->api('POST', '/api/purchase-orders', ['supplierId' => $this->supplierId, 'lines' => [['productId' => $this->coffee, 'quantity' => 2_000, 'packs' => 2]]]);
        $invoice = $this->invoice(['orderId' => $order['id']]);
        self::assertSame([], $this->api('GET', '/api/purchase-orders'));
        self::assertSame(0, $this->product()['ordered']);
        // Facture rouverte : la livraison est de nouveau attendue
        $this->api('POST', '/api/invoices/'.$invoice['id'].'/reopen');
        self::assertSame([$order['id']], array_column($this->api('GET', '/api/purchase-orders'), 'id'));

        $this->loginAs($this->createCafe('Voisin'));
        self::assertSame([], $this->api('GET', '/api/purchase-orders'));
        $this->api('POST', '/api/purchase-orders/'.$order['id'].'/cancel');
        self::assertResponseStatusCodeSame(404);
        $this->api('POST', '/api/invoices/manual', ['orderId' => $order['id']]);
        self::assertResponseStatusCodeSame(404);
    }

    public function testLineKeptOutOfTheStock(): void
    {
        $before = $this->product()['quantity'];
        $invoice = $this->invoice([], ['tracked' => false, 'productId' => null, 'conversion' => null, 'vatRate' => 19, 'designation' => 'Livraison']);
        self::assertSame([false, 19], [$invoice['lines'][0]['tracked'], $invoice['lines'][0]['vatRate']]);
        self::assertSame($before, $this->product()['quantity']);
        self::assertSame(64_000, $this->due());
    }

    public function testSupplierPhoneAndChosenSupplier(): void
    {
        self::assertSame('+216 71 000 000', $this->api('GET', '/api/suppliers')[0]['phone']);
        $this->api('PATCH', '/api/suppliers/'.$this->supplierId, ['phone' => '71 00']);
        self::assertResponseStatusCodeSame(422);
        $this->api('PATCH', '/api/products/'.$this->coffee, ['minThreshold' => 3_000, 'supplierId' => $this->supplierId]);
        $group = array_values(array_filter($this->api('GET', '/api/purchase-order'), static fn ($g) => \in_array('Café en grain', array_column($g['lines'], 'product'), true)))[0];
        self::assertSame('Torréfaction du Sud', $group['supplier']['name']);
        $this->loginAs($this->createCafe('Voisin'));
        $this->api('PATCH', '/api/products/'.array_column($this->api('GET', '/api/products'), 'id', 'name')['Café en grain'], ['supplierId' => $this->supplierId]);
        self::assertResponseStatusCodeSame(404);
    }

    public function testEmployeeCannotOrderPayOrCancel(): void
    {
        $this->invoice();
        $loss = $this->api('POST', '/api/stock/'.$this->coffee.'/losses', ['quantity' => 100, 'reason' => 'Cassé'])['id'];
        $account = $this->api('POST', '/api/accounts', ['email' => $email = sprintf('e-%s@example.test', bin2hex(random_bytes(4))), 'role' => 'employee']);
        $this->logout();
        $this->useToken($this->api('POST', '/api/login', ['email' => $email, 'password' => $account['temporaryPassword']])['token']);
        $this->api('PATCH', '/api/me', ['currentPassword' => $account['temporaryPassword'], 'newPassword' => 'un-autre-mot-de-passe']);
        foreach (['/api/stock/movements/'.$loss.'/cancel', '/api/purchase-orders', '/api/invoices/manual', '/api/invoices/1/payment', '/api/inventory/0123456789abcdef/cancel'] as $path) {
            $this->api('POST', $path, []);
            self::assertResponseStatusCodeSame(403, $path);
        }
    }

    public function testLeakEquationIgnoresACancelledInventory(): void
    {
        $day = static fn (int $ago) => date('Y-m-d', strtotime("-$ago days"));
        $this->invoice(['issuedOn' => $day(6)]);
        $this->api('POST', '/api/inventory', ['date' => $day(5), 'counts' => [['productId' => $this->coffee, 'counted' => 2_000]]]);
        $this->api('POST', '/api/stock/'.$this->coffee.'/losses', ['quantity' => 100, 'reason' => 'Renversé', 'date' => $day(3)]);
        $wrong = $this->api('POST', '/api/inventory', ['date' => $day(2), 'counts' => [['productId' => $this->coffee, 'counted' => 200]]]);
        $this->api('POST', '/api/inventory/'.$wrong['batch'].'/cancel');
        $this->api('POST', '/api/inventory', ['date' => $day(1), 'counts' => [['productId' => $this->coffee, 'counted' => 1_800]]]);
        $e = $this->api('GET', '/api/leaks/products/'.$this->coffee.'?days=30')['equation'];
        self::assertSame(['from' => $day(5), 'to' => $day(1), 'start' => 2_000, 'bought' => 0, 'sold' => 0, 'losses' => 100, 'left' => 1_900, 'counted' => 1_800, 'missing' => 100], $e);
    }
}
