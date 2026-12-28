<?php

namespace App\Tests\Functional;

/**
 * Boucle complète de la première version : facture → stock → clôture → statistiques.
 */
final class StockLoopTest extends ApiTestCase
{
    private array $products;
    private array $articles;
    private int $supplierId;

    protected function setUp(): void
    {
        parent::setUp();
        $this->loginAs($this->createCafe());
        $this->products = array_column($this->api('GET', '/api/products'), 'id', 'name');
        $this->articles = array_column($this->api('GET', '/api/articles'), 'id', 'name');
        $this->supplierId = $this->api('POST', '/api/suppliers', ['name' => 'Torréfaction du Sud', 'taxId' => '1234567/A/M/000'])['id'];
    }

    public function testNewAccountHasDefaultRecipes(): void
    {
        $cappuccino = self::byName($this->api('GET', '/api/articles'), 'Cappuccino');
        self::assertSame(['Café en grain' => 14, 'Lait' => 120], array_column($cappuccino['recipe'], 'quantity', 'product'));
        self::assertSame('Boissons chaudes', $cappuccino['category']);
    }

    public function testInvoiceThenClosureUpdatesStockAndDashboard(): void
    {
        // Facture : 2 kg de café et 12 L de lait
        $this->validateInvoice('F-118', [
            ['designation' => 'Café grain Lavazza 1 kg', 'quantity' => 2, 'unit' => 'u', 'unitPrice' => 32_000, 'total' => 64_000, 'productId' => $this->products['Café en grain'], 'conversion' => 1000],
            ['designation' => 'Lait demi-écrémé 1 L', 'quantity' => 12, 'unit' => 'u', 'unitPrice' => 1_500, 'total' => 18_000, 'productId' => $this->products['Lait'], 'conversion' => 1000],
        ]);
        self::assertSame(2000, $this->stock('Café en grain')['quantity']);
        self::assertSame(64_000, $this->stock('Café en grain')['value']);
        self::assertSame(12_000, $this->stock('Lait')['quantity']);

        // Caisse 1 : 40 expressos et 10 cappuccinos, libellés reconnus par le nom de l'article
        $closure = $this->upload('/api/closures', 2, ['register' => '1', 'businessDate' => '2026-12-02']);
        self::assertResponseStatusCodeSame(202);
        self::assertSame(2, $closure['pageCount']);
        $closure = $this->api('PUT', '/api/closures/'.$closure['id'], [
            'totalCollected' => 95_000, 'cashAmount' => 70_000, 'cardAmount' => 25_000,
            'lines' => [
                ['label' => 'EXPRESSO', 'quantity' => 40, 'amount' => 60_000],
                ['label' => 'cappuccino', 'quantity' => 10, 'amount' => 35_000],
            ],
        ]);
        self::assertSame(['Expresso', 'Cappuccino'], array_column($closure['lines'], 'article'));
        self::assertSame([], $closure['issues']);
        $this->api('POST', '/api/closures/'.$closure['id'].'/validate');
        self::assertResponseIsSuccessful();

        self::assertSame(2000 - 50 * 14, $this->stock('Café en grain')['quantity']);
        self::assertSame(12_000 - 10 * 120, $this->stock('Lait')['quantity']);

        // Caisse 2, même jour : les deux bordereaux s'additionnent
        $this->validateClosure('2', '2026-12-02', 20_000, [['label' => 'EXPRESSO', 'quantity' => 10, 'amount' => 15_000], ['label' => 'Thé', 'quantity' => 5, 'amount' => 5_000]], expectedIssues: false);
        self::assertSame(2000 - 60 * 14, $this->stock('Café en grain')['quantity']);

        // Tableau de bord du jour
        $dashboard = $this->api('GET', '/api/dashboard?from=2026-12-02&to=2026-12-02');
        self::assertSame(115_000, $dashboard['revenue']);
        self::assertSame(['date' => '2026-12-02', 'revenue' => 115_000], $dashboard['revenueByDay'][0]);
        self::assertSame(['article' => 'Expresso', 'quantity' => 50, 'amount' => 75_000], $dashboard['salesByArticle'][0]);
        $coffee = self::byName($dashboard['consumption'], 'Café en grain', 'product');
        self::assertSame(60 * 14, $coffee['quantity']);
        self::assertSame(60 * 14 * 32, $coffee['cost']);
    }

    public function testSupplierDesignationIsLearned(): void
    {
        $this->validateInvoice('F-1', [
            ['designation' => 'Café grain Lavazza 1 kg', 'quantity' => 1, 'unitPrice' => 32_000, 'total' => 32_000, 'productId' => $this->products['Café en grain'], 'conversion' => 1000],
        ]);

        // Facture suivante du même fournisseur : la correspondance est proposée automatiquement
        $invoice = $this->upload('/api/invoices');
        $invoice = $this->api('PUT', '/api/invoices/'.$invoice['id'], [
            'supplierId' => $this->supplierId, 'number' => 'F-2', 'issuedOn' => '2026-12-03',
            'lines' => [['designation' => 'CAFE GRAIN  lavazza 1 kg', 'quantity' => 3, 'unitPrice' => 33_000, 'total' => 99_000]],
        ]);
        self::assertSame($this->products['Café en grain'], $invoice['lines'][0]['productId']);
        self::assertEquals(1000, $invoice['lines'][0]['conversion']);
        self::assertSame(3000, $invoice['lines'][0]['baseQuantity']);
    }

    public function testDuplicateInvoiceIsRejected(): void
    {
        $line = [['designation' => 'Sucre 1 kg', 'quantity' => 1, 'unitPrice' => 2_000, 'total' => 2_000, 'productId' => $this->products['Chocolat en poudre'], 'conversion' => 1000]];
        $this->validateInvoice('F-77', $line);

        $invoice = $this->upload('/api/invoices');
        $this->api('PUT', '/api/invoices/'.$invoice['id'], ['supplierId' => $this->supplierId, 'number' => 'f-77', 'issuedOn' => '2026-12-04', 'lines' => $line]);
        $response = $this->api('POST', '/api/invoices/'.$invoice['id'].'/validate');

        self::assertResponseStatusCodeSame(422);
        self::assertStringContainsString('Doublon', $response['errors'][0]);
        self::assertSame(1000, $this->stock('Chocolat en poudre')['quantity'], 'Le doublon ne doit pas entrer en stock.');
    }

    public function testInvoiceCannotBeValidatedWithUnmappedLine(): void
    {
        $invoice = $this->upload('/api/invoices');
        $this->api('PUT', '/api/invoices/'.$invoice['id'], [
            'supplierId' => $this->supplierId, 'number' => 'F-9', 'issuedOn' => '2026-12-01',
            'lines' => [['designation' => 'Gobelets 25 cl', 'quantity' => 1, 'unitPrice' => 9_000, 'total' => 9_000]],
        ]);
        $response = $this->api('POST', '/api/invoices/'.$invoice['id'].'/validate');

        self::assertResponseStatusCodeSame(422);
        self::assertStringContainsString('Gobelets 25 cl', $response['errors'][0]);
    }

    public function testSecondClosureForSameRegisterAndDayIsRejected(): void
    {
        $this->validateClosure('1', '2026-12-02', 1_500, [['label' => 'Expresso', 'quantity' => 1, 'amount' => 1_500]]);

        $closure = $this->upload('/api/closures', 1, ['register' => '1', 'businessDate' => '2026-12-02']);
        $this->api('PUT', '/api/closures/'.$closure['id'], ['lines' => [['label' => 'Expresso', 'quantity' => 2]]]);
        $response = $this->api('POST', '/api/closures/'.$closure['id'].'/validate');

        self::assertResponseStatusCodeSame(422);
        self::assertStringContainsString('Doublon', $response['errors'][0]);
    }

    public function testCashRegisterLabelIsLearned(): void
    {
        $closure = $this->upload('/api/closures', 1, ['businessDate' => '2026-12-01']);
        $closure = $this->api('PUT', '/api/closures/'.$closure['id'], ['lines' => [['label' => 'CAF.CREME GM', 'quantity' => 4]]]);
        self::assertNull($closure['lines'][0]['articleId']);
        self::assertSame('lines.0.article', $closure['issues'][0]['field']);

        $this->api('PUT', '/api/closures/'.$closure['id'], ['lines' => [['label' => 'CAF.CREME GM', 'quantity' => 4, 'articleId' => $this->articles['Café latte']]]]);
        $this->api('POST', '/api/closures/'.$closure['id'].'/validate');
        self::assertResponseIsSuccessful();

        $next = $this->upload('/api/closures', 1, ['businessDate' => '2026-12-02']);
        $next = $this->api('PUT', '/api/closures/'.$next['id'], ['lines' => [['label' => 'caf.creme gm', 'quantity' => 2]]]);
        self::assertSame('Café latte', $next['lines'][0]['article']);
    }

    public function testUnknownSalesBecomeNewArticles(): void
    {
        $closure = $this->upload('/api/closures', 1, ['businessDate' => '2026-12-01']);
        $closure = $this->api('PUT', '/api/closures/'.$closure['id'], ['totalCollected' => 57_000, 'lines' => [
            ['label' => 'COUSCOUS POISSON', 'quantity' => 2, 'amount' => 36_000],
            ['label' => 'couscous poisson', 'quantity' => 1, 'amount' => 18_000],
            ['label' => 'EXPRESSO', 'quantity' => 2, 'amount' => 3_000],
        ]]);
        self::assertStringContainsString('nouvel article', $closure['issues'][0]['message']);

        // Validation : l'article est créé au prix du ticket, une seule fois, et les ventes s'y rattachent
        $closure = $this->api('POST', '/api/closures/'.$closure['id'].'/validate');
        self::assertResponseIsSuccessful();
        self::assertSame(['Couscous poisson', 'Couscous poisson', 'Expresso'], array_column($closure['lines'], 'article'));
        $couscous = self::byName($this->api('GET', '/api/articles'), 'Couscous poisson');
        self::assertSame(18_000, $couscous['salePrice']);
        self::assertSame('À classer', $couscous['category']);
        self::assertFalse($couscous['visibleOnMenu']);
        // Sans recette, il ne sort rien du stock ; l'expresso, lui, sort bien
        self::assertSame(-28, $this->stock('Café en grain')['quantity']);
    }

    public function testSyrupIsSoldByTheDose(): void
    {
        $this->validateInvoice('S-1', [
            ['designation' => 'Sirop fraise 70 cl', 'quantity' => 3, 'unitPrice' => 8_400, 'total' => 25_200, 'productId' => $this->products['Sirop'], 'conversion' => 700],
        ]);
        $this->validateClosure('1', '2026-12-02', 50_000, [['label' => 'Sirop', 'quantity' => 50, 'amount' => 50_000]]);

        $syrup = $this->stock('Sirop');
        self::assertSame(2100 - 1000, $syrup['quantity']);
        self::assertSame('1 plein + entamé : 400 ml', $syrup['display']);
    }

    public function testLossInventoryAndAlerts(): void
    {
        $this->api('PATCH', '/api/products/'.$this->products['Lait'], ['minThreshold' => 5000]);
        $this->validateInvoice('L-1', [
            ['designation' => 'Lait 1 L', 'quantity' => 6, 'unitPrice' => 1_500, 'total' => 9_000, 'productId' => $this->products['Lait'], 'conversion' => 1000],
        ]);
        self::assertSame([], $this->api('GET', '/api/alerts')['lowStock']);

        $loss = $this->api('POST', '/api/stock/'.$this->products['Lait'].'/losses', ['quantity' => 1500, 'reason' => 'Briques percées']);
        self::assertResponseStatusCodeSame(201);
        self::assertSame(-2_250, $loss['value']);
        self::assertSame('Lait', $this->api('GET', '/api/alerts')['lowStock'][0]['name']);

        // Inventaire : 4 L comptés pour 4,5 L théoriques
        $inventory = $this->api('POST', '/api/inventory', ['counts' => [['productId' => $this->products['Lait'], 'counted' => 4000]]]);
        self::assertSame(-500, $inventory['gaps'][0]['gap']);
        self::assertSame(-750, $inventory['totalGapValue']);

        $movements = $this->api('GET', '/api/stock/'.$this->products['Lait'].'/movements')['movements'];
        self::assertSame(['inventory', 'loss', 'purchase'], array_column($movements, 'type'));
    }

    public function testValuationMethodSettingWarnsForLifo(): void
    {
        $settings = $this->api('PATCH', '/api/settings', ['valuationMethod' => 'lifo']);
        self::assertSame('lifo', $settings['valuationMethod']);
        self::assertNotNull($settings['valuationWarning']);

        $this->api('PATCH', '/api/settings', ['valuationMethod' => 'peps']);
        self::assertResponseStatusCodeSame(422);
    }

    public function testDashboardShowsTodayButComparesCompleteDaysOnly(): void
    {
        $today = (new \DateTimeImmutable('today'))->format('Y-m-d');
        $dashboard = $this->api('GET', '/api/dashboard');
        self::assertSame($today, $dashboard['period']['to']);
        self::assertFalse($dashboard['dayComplete']);

        // Deux services (matin et soir) : le matin compte dans les ventes du jour, la journée reste entamée
        $this->validateClosure('Matin', $today, 15_000, [['label' => 'EXPRESSO', 'quantity' => 10, 'amount' => 15_000]]);
        $dashboard = $this->api('GET', '/api/dashboard');
        self::assertSame(15_000, array_column($dashboard['revenueByDay'], 'revenue', 'date')[$today] ?? null);
        self::assertFalse($dashboard['dayComplete']);
        $this->validateClosure('Soir', $today, 15_000, [['label' => 'EXPRESSO', 'quantity' => 10, 'amount' => 15_000]]);
        self::assertTrue($this->api('GET', '/api/dashboard')['dayComplete']);
    }

    public function testTillSaleNeverCompletesTheDayButClosingDoes(): void
    {
        $this->api('PATCH', '/api/settings', ['salesMode' => 'register']);
        $article = $this->api('GET', '/api/articles')[0]['id'];
        $this->api('PATCH', '/api/articles/'.$article, ['salePrice' => 3_000]);
        // Un seul service prévu : le premier ticket de caisse ne termine pas la journée
        $em = static::getContainer()->get('doctrine')->getManager();
        $em->getConnection()->executeStatement('DELETE FROM planning_rules');
        $this->api('POST', '/api/till/sell', ['lines' => [['articleId' => $article, 'quantity' => 1]], 'payment' => 'cash']);
        self::assertResponseStatusCodeSame(201);
        self::assertFalse($this->api('GET', '/api/dashboard')['dayComplete']);
        // Clôturée, la journée est complète ; rouverte, elle ne l'est plus
        $this->api('POST', '/api/day/close');
        self::assertResponseIsSuccessful();
        self::assertTrue($this->api('GET', '/api/dashboard')['dayComplete']);
        $this->api('POST', '/api/day/reopen');
        self::assertFalse($this->api('GET', '/api/dashboard')['dayComplete']);
    }

    public function testNoPercentageWithoutAValidComparisonPeriod(): void
    {
        $day = static fn (int $n) => (new \DateTimeImmutable('today'))->modify("$n days")->format('Y-m-d');
        $line = [['label' => 'EXPRESSO', 'quantity' => 10, 'amount' => 15_000]];
        // Ventes la semaine d'avant et ce matin seulement : aucune journée complète à comparer, donc pas de « −100 % »
        $this->validateClosure('Matin', $day(-9), 15_000, $line);
        $this->validateClosure('Matin', $day(0), 47_700, [['label' => 'EXPRESSO', 'quantity' => 30, 'amount' => 47_700]]);
        $dashboard = $this->api('GET', '/api/dashboard');
        self::assertFalse($dashboard['dayComplete']);
        self::assertNull($dashboard['revenueChange']);

        // Une journée complète hier : la comparaison redevient valable (30 000 contre 15 000 : +100 %)
        $this->validateClosure('Matin', $day(-1), 15_000, $line);
        $this->validateClosure('Soir', $day(-1), 15_000, $line);
        self::assertSame(100.0, (float) $this->api('GET', '/api/dashboard')['revenueChange']);
    }

    public function testScannedDocumentCanBeCancelledEvenOnceValidated(): void
    {
        $invoice = $this->upload('/api/invoices');
        $this->client->request('DELETE', '/api/invoices/'.$invoice['id'], server: $this->authServer());
        self::assertResponseStatusCodeSame(204);
        $this->api('GET', '/api/invoices/'.$invoice['id']);
        self::assertResponseStatusCodeSame(404);

        $closure = $this->upload('/api/closures', 1, ['register' => '1', 'businessDate' => '2026-12-02']);
        $this->client->request('DELETE', '/api/closures/'.$closure['id'], server: $this->authServer());
        self::assertResponseStatusCodeSame(204);

        $validated = $this->validateInvoice('F-300', [
            ['designation' => 'Café grain Lavazza 1 kg', 'quantity' => 1, 'unit' => 'u', 'unitPrice' => 32_000, 'total' => 32_000, 'productId' => $this->products['Café en grain'], 'conversion' => 1000],
        ]);
        self::assertSame(1000, $this->stock('Café en grain')['quantity']);
        // Validée, elle s'annule aussi : le stock revient à son état d'avant
        $this->client->request('DELETE', '/api/invoices/'.$validated['id'], server: $this->authServer());
        self::assertResponseStatusCodeSame(204);
        self::assertSame(0, $this->stock('Café en grain')['quantity']);
    }

    public function testValidatedDocumentCanBeReopenedAndCorrected(): void
    {
        $invoice = $this->validateInvoice('F-400', [
            ['designation' => 'Café grain Lavazza 1 kg', 'quantity' => 3, 'unit' => 'u', 'unitPrice' => 32_000, 'total' => 96_000, 'productId' => $this->products['Café en grain'], 'conversion' => 1000],
        ]);
        $closure = $this->validateClosure('1', '2026-12-02', 15_000, [['label' => 'EXPRESSO', 'quantity' => 10, 'amount' => 15_000]]);
        self::assertSame(3000 - 140, $this->stock('Café en grain')['quantity']);

        // Le ticket comptait 10 expressos au lieu de 20 : on le rouvre, le stock revient
        $reopened = $this->api('POST', '/api/closures/'.$closure['id'].'/reopen');
        self::assertResponseIsSuccessful();
        self::assertSame('to_verify', $reopened['status']);
        self::assertSame(3000, $this->stock('Café en grain')['quantity']);
        self::assertSame(96_000, $this->stock('Café en grain')['value']);
        $this->api('PUT', '/api/closures/'.$closure['id'], ['totalCollected' => 30_000, 'lines' => [['label' => 'EXPRESSO', 'quantity' => 20, 'amount' => 30_000]]]);
        $this->api('POST', '/api/closures/'.$closure['id'].'/validate');
        self::assertResponseIsSuccessful();
        self::assertSame(3000 - 280, $this->stock('Café en grain')['quantity']);

        // La facture comptait 3 kg au lieu de 2 : même chose
        $this->api('POST', '/api/invoices/'.$invoice['id'].'/reopen');
        self::assertResponseIsSuccessful();
        self::assertSame(-280, $this->stock('Café en grain')['quantity']);
        $this->api('PUT', '/api/invoices/'.$invoice['id'], ['totalExclTax' => 64_000, 'lines' => [
            ['designation' => 'Café grain Lavazza 1 kg', 'quantity' => 2, 'unit' => 'u', 'unitPrice' => 32_000, 'total' => 64_000, 'productId' => $this->products['Café en grain'], 'conversion' => 1000],
        ]]);
        // Le total TTC est resté celui de 3 kg : refusé tant que le gérant ne le corrige pas
        $refused = $this->api('POST', '/api/invoices/'.$invoice['id'].'/validate');
        self::assertResponseStatusCodeSame(422);
        self::assertStringContainsString('TTC', $refused['errors'][0]);
        $this->api('PUT', '/api/invoices/'.$invoice['id'], ['totalTax' => 12_160, 'totalInclTax' => 64_000 + 12_160 + 1_000]);
        $this->api('POST', '/api/invoices/'.$invoice['id'].'/validate');
        self::assertResponseIsSuccessful();
        self::assertSame(2000 - 280, $this->stock('Café en grain')['quantity']);
        self::assertSame((2000 - 280) * 32, $this->stock('Café en grain')['value']);

        // Un document à vérifier ne se rouvre pas
        $this->api('POST', '/api/invoices/'.$this->upload('/api/invoices')['id'].'/reopen');
        self::assertResponseStatusCodeSame(422);
    }

    public function testCoversGiveTheAverageTicket(): void
    {
        $this->validateClosure('1', '2026-12-02', 60_000, [['label' => 'EXPRESSO', 'quantity' => 40, 'amount' => 60_000]]);
        $closure = $this->upload('/api/closures', 1, ['register' => '2', 'businessDate' => '2026-12-02']);
        $closure = $this->api('PUT', '/api/closures/'.$closure['id'], ['totalCollected' => 90_000, 'covers' => 12, 'lines' => [['label' => 'EXPRESSO', 'quantity' => 60, 'amount' => 90_000]]]);
        self::assertSame(12, $closure['covers']);
        self::assertSame(7_500, $closure['averageTicket']);

        // À vérifier : pas encore dans les chiffres du jour
        self::assertNull($this->api('GET', '/api/day?date=2026-12-02')['covers']);
        $this->api('POST', '/api/closures/'.$closure['id'].'/validate', ['confirm' => true]);
        // Ticket moyen du jour : seulement sur la caisse où les couverts sont indiqués
        $day = $this->api('GET', '/api/day?date=2026-12-02');
        self::assertSame(12, $day['covers']);
        self::assertSame(7_500, $day['averageTicket']);
    }

    public function testPurchaseOrderSuggestsWhatToOrderFromEachSupplier(): void
    {
        $this->validateInvoice('F-500', [
            ['designation' => 'Café grain Lavazza 1 kg', 'quantity' => 2, 'unit' => 'u', 'unitPrice' => 32_000, 'total' => 64_000, 'productId' => $this->products['Café en grain'], 'conversion' => 1000],
        ]);
        $this->api('PATCH', '/api/products/'.$this->products['Café en grain'], ['minThreshold' => 3000]);
        self::assertResponseIsSuccessful();

        $order = $this->api('GET', '/api/purchase-order');
        self::assertResponseIsSuccessful();
        self::assertNotNull($order[0]['supplier']);
        $coffee = self::byName($order[0]['lines'], 'Café en grain', 'product');
        // Stock 2 kg, seuil 3 kg : on remonte à 6 kg, soit 4 paquets d'1 kg
        self::assertSame('Café grain Lavazza 1 kg', $coffee['designation']);
        self::assertSame(4, $coffee['suggested']);
        self::assertSame(32_000, $coffee['unitPrice']);
    }

    public function testOwnerCanResetTheDayOrTheWholeBase(): void
    {
        $today = (new \DateTimeImmutable('today'))->format('Y-m-d');
        $this->validateInvoice('R-1', [
            ['designation' => 'Café grain Lavazza 1 kg', 'quantity' => 2, 'unit' => 'u', 'unitPrice' => 32_000, 'total' => 64_000, 'productId' => $this->products['Café en grain'], 'conversion' => 1000],
        ]);
        $this->validateClosure('1', $today, 15_000, [['label' => 'EXPRESSO', 'quantity' => 10, 'amount' => 15_000]]);
        $this->api('POST', '/api/stock/'.$this->products['Café en grain'].'/losses', ['quantity' => 100, 'reason' => 'Renversé']);
        self::assertSame(2000 - 140 - 100, $this->stock('Café en grain')['quantity']);

        // Confirmation obligatoire
        $this->api('POST', '/api/settings/reset', ['scope' => 'day', 'confirm' => 'oui']);
        self::assertResponseStatusCodeSame(422);

        // La journée : tout ce qui a été saisi aujourd'hui disparaît, le stock revient à zéro
        $result = $this->api('POST', '/api/settings/reset', ['scope' => 'day', 'confirm' => 'effacer']);
        self::assertResponseIsSuccessful();
        self::assertSame(['closures' => 1, 'invoices' => 1, 'movements' => 1, 'expenses' => 0, 'transfers' => 0], $result['deleted']);
        self::assertSame(0, $this->stock('Café en grain')['quantity']);
        self::assertSame([], $this->api('GET', '/api/invoices'));

        // Toute la base, carte gardée : les articles restent
        $this->validateInvoice('R-2', [
            ['designation' => 'Café grain Lavazza 1 kg', 'quantity' => 1, 'unit' => 'u', 'unitPrice' => 32_000, 'total' => 32_000, 'productId' => $this->products['Café en grain'], 'conversion' => 1000],
        ]);
        $this->api('POST', '/api/settings/reset', ['scope' => 'all', 'keepCatalog' => true, 'confirm' => 'EFFACER']);
        self::assertResponseIsSuccessful();
        self::assertSame(0, $this->stock('Café en grain')['quantity']);
        self::assertNotEmpty($this->api('GET', '/api/articles'));

        // Toute la base, carte comprise
        $this->api('POST', '/api/settings/reset', ['scope' => 'all', 'keepCatalog' => false, 'confirm' => 'EFFACER']);
        self::assertResponseIsSuccessful();
        self::assertSame([], $this->api('GET', '/api/articles'));
        self::assertSame([], $this->api('GET', '/api/stock')['products']);
        $this->api('GET', '/api/me');
        self::assertResponseIsSuccessful();
    }

    public function testUploadRejectsNonImageFiles(): void
    {
        $response = $this->upload('/api/invoices', 1, [], base64_encode('ceci n\'est pas une image'));
        self::assertResponseStatusCodeSame(422);
        self::assertStringContainsString('format non accepté', $response['errors'][0]);
    }

    public function testPageImageIsServedOnlyToItsOwner(): void
    {
        $invoice = $this->upload('/api/invoices');
        $this->client->request('GET', '/api/invoices/'.$invoice['id'].'/pages/1');
        self::assertResponseStatusCodeSame(401);
    }

    public function testDayReportListsWhatWasSoldAndSpent(): void
    {
        $this->validateInvoice('F-200', [
            ['designation' => 'Café grain Lavazza 1 kg', 'quantity' => 2, 'unit' => 'u', 'unitPrice' => 32_000, 'total' => 64_000, 'productId' => $this->products['Café en grain'], 'conversion' => 1000],
        ]);
        $this->validateClosure('1', '2026-12-02', 65_000, [
            ['label' => 'EXPRESSO', 'quantity' => 40, 'amount' => 60_000],
            ['label' => 'Thé', 'quantity' => 5, 'amount' => 5_000],
        ]);
        // Caisse 2 pas encore vérifiée, avec une ligne que l'application ne connaît pas
        $second = $this->upload('/api/closures', 1, ['register' => '2', 'businessDate' => '2026-12-02']);
        $this->api('PUT', '/api/closures/'.$second['id'], ['totalCollected' => 15_000, 'lines' => [['label' => 'Gaufre maison', 'quantity' => 3, 'amount' => 15_000]]]);
        $categories = array_column($this->api('GET', '/api/expense-categories'), 'id', 'name');
        $this->api('POST', '/api/expenses', ['categoryId' => $categories['Loyer'], 'label' => 'Loyer décembre', 'date' => '2026-12-02', 'amountExclTax' => 50_000]);
        self::assertResponseIsSuccessful();
        // Facture lue mais pas encore vérifiée : listée, hors du total
        $pending = $this->upload('/api/invoices');
        $this->api('PUT', '/api/invoices/'.$pending['id'], ['issuedOn' => '2026-12-02', 'totalInclTax' => 20_000]);

        $day = $this->api('GET', '/api/day?date=2026-12-02');
        self::assertResponseIsSuccessful();
        // La caisse 2 attend d'être vérifiée : ses 15,000 DT sont annoncés à part
        self::assertSame([65_000, 15_000], [$day['revenue'], $day['pendingRevenue']]);
        self::assertSame(50_000, $day['spent']);
        self::assertSame(20_000, $day['pendingSpent']);
        self::assertSame(15_000, $day['balance']);
        self::assertTrue($day['expenses'][1]['toVerify']);
        self::assertSame(45, $day['itemsSold']);
        self::assertSame([2, 1], [$day['closures'], $day['closuresToVerify']]);
        self::assertSame(['Expresso', 'Thé'], array_column($day['articles'], 'name'));
        self::assertSame(40, $day['articles'][0]['quantity']);
        self::assertSame(0.923, $day['articles'][0]['share']);
        self::assertFalse($day['articles'][0]['hasPhoto']);
        self::assertSame([], $day['unmatched']);
        self::assertSame(2, $day['drawersToCount']);
        self::assertSame([['category' => 'Loyer', 'amount' => 50_000]], $day['expensesByCategory']);
        self::assertCount(7, $day['week']);
        self::assertSame(['date' => '2026-11-30', 'revenue' => 0, 'spent' => 0], $day['week'][0]);
        // La facture du 1er décembre compte dans les dépenses de ce jour-là
        self::assertSame(64_000 + 12_160 + 1_000, $day['week'][1]['spent']);
        self::assertSame(65_000, $day['week'][2]['revenue']);
        self::assertSame(50_000, $day['week'][2]['spent']);

        // Jour sans activité
        $empty = $this->api('GET', '/api/day?date=2026-12-03');
        self::assertSame([0, 0, []], [$empty['revenue'], $empty['spent'], $empty['articles']]);
        $this->api('GET', '/api/day?date=demain');
        self::assertResponseStatusCodeSame(422);
    }

    public function testArticlePhoto(): void
    {
        $id = $this->articles['Expresso'];
        $this->rawGet("/api/articles/$id/photo");
        self::assertResponseStatusCodeSame(404);

        $path = tempnam(sys_get_temp_dir(), 'photo');
        file_put_contents($path, base64_decode(self::PNG, true));
        $this->client->request('POST', "/api/articles/$id/photo", [], ['photo' => new \Symfony\Component\HttpFoundation\File\UploadedFile($path, 'expresso.png', null, null, true)], $this->authServer());
        self::assertResponseIsSuccessful();
        self::assertTrue(self::byName($this->api('GET', '/api/articles'), 'Expresso')['hasPhoto']);

        $this->rawGet("/api/articles/$id/photo");
        self::assertResponseIsSuccessful();
        self::assertSame('image/png', $this->client->getResponse()->headers->get('Content-Type'));

        $this->api('DELETE', "/api/articles/$id/photo");
        self::assertResponseIsSuccessful();
        self::assertFalse(self::byName($this->api('GET', '/api/articles'), 'Expresso')['hasPhoto']);
    }

    private function validateInvoice(string $number, array $lines): array
    {
        $invoice = $this->upload('/api/invoices');
        self::assertResponseStatusCodeSame(202);
        self::assertSame('to_verify', $invoice['status']);
        $total = array_sum(array_column($lines, 'total'));
        $this->api('PUT', '/api/invoices/'.$invoice['id'], [
            'supplierId' => $this->supplierId, 'number' => $number, 'issuedOn' => '2026-12-01',
            'totalExclTax' => $total, 'totalTax' => (int) round($total * 0.19), 'stampDuty' => 1_000,
            'totalInclTax' => $total + (int) round($total * 0.19) + 1_000,
            'lines' => $lines,
        ]);
        $invoice = $this->api('POST', '/api/invoices/'.$invoice['id'].'/validate');
        self::assertResponseIsSuccessful();
        self::assertSame('validated', $invoice['status']);

        return $invoice;
    }

    private function validateClosure(string $register, string $date, int $total, array $lines, bool $expectedIssues = false): array
    {
        $closure = $this->upload('/api/closures', 1, ['register' => $register, 'businessDate' => $date]);
        $closure = $this->api('PUT', '/api/closures/'.$closure['id'], ['totalCollected' => $total, 'lines' => $lines]);
        if (!$expectedIssues) {
            self::assertSame([], $closure['issues']);
        }
        $closure = $this->api('POST', '/api/closures/'.$closure['id'].'/validate');
        self::assertResponseIsSuccessful();

        return $closure;
    }

    private function stock(string $name): array
    {
        return self::byName($this->api('GET', '/api/stock')['products'], $name);
    }
}
