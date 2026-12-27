<?php

namespace App\Tests\Functional;

/**
 * Comptabilité simplifiée et trésorerie, à partir des factures et clôtures validées.
 */
final class AccountingTest extends ApiTestCase
{
    private array $products;
    private array $articles;
    private array $categories;
    private int $supplierId;
    private string $today;

    protected function setUp(): void
    {
        parent::setUp();
        $this->loginAs($this->createCafe());
        $this->today = (new \DateTimeImmutable('today'))->format('Y-m-d');
        $this->products = array_column($this->api('GET', '/api/products'), 'id', 'name');
        $this->articles = array_column($this->api('GET', '/api/articles'), 'id', 'name');
        $this->categories = array_column($this->api('GET', '/api/expense-categories'), 'id', 'name');
        $this->supplierId = $this->api('POST', '/api/suppliers', ['name' => 'Torréfaction du Sud'])['id'];
        $this->api('PATCH', '/api/articles/'.$this->articles['Expresso'], ['salePrice' => 1_500, 'vatRate' => 19]);
    }

    public function testNewAccountHasExpenseCategoriesWithAccounts(): void
    {
        $categories = $this->api('GET', '/api/expense-categories');
        self::assertSame('6132', self::byName($categories, 'Loyer')['accountCode']);
        self::assertTrue(self::byName($categories, 'Achats de marchandises')['goods']);
        self::assertFalse(self::byName($categories, 'Remboursement de crédit (capital)')['operatingExpense']);

        // Le comptable ajuste un compte
        $this->api('PATCH', '/api/expense-categories/'.$this->categories['Loyer'], ['accountCode' => '6130']);
        self::assertSame('6130', self::byName($this->api('GET', '/api/expense-categories'), 'Loyer')['accountCode']);
    }

    public function testMonthlyStatementVatAndMaterialCost(): void
    {
        // Achat : 2 kg de café à 32 DT HT, TVA 19 %, timbre 1 DT
        $this->goodsInvoice('F-1', 2, 32_000);
        // Ventes : 40 expressos à 1,500 DT TTC = 60 DT TTC dont TVA 60 × 19/119 = 9,580 DT
        $this->closure('1', 60_000, 50_000, 10_000, [['label' => 'Expresso', 'quantity' => 40, 'amount' => 60_000]]);
        // Frais généraux scannés : électricité 50 DT HT + 9,500 DT de TVA
        $invoice = $this->upload('/api/invoices');
        $this->api('PUT', '/api/invoices/'.$invoice['id'], [
            'kind' => 'overhead', 'categoryId' => $this->categories['Électricité, eau, gaz'],
            'supplierId' => $this->api('POST', '/api/suppliers', ['name' => 'STEG'])['id'],
            'number' => 'E-77', 'issuedOn' => $this->today, 'totalExclTax' => 50_000, 'totalTax' => 9_500, 'totalInclTax' => 59_500,
        ]);
        $validated = $this->api('POST', '/api/invoices/'.$invoice['id'].'/validate');
        self::assertResponseIsSuccessful();
        self::assertSame('overhead', $validated['kind']);
        self::assertSame(0, $this->stock('Café en grain') - 2000 + 40 * 14, 'Une facture de frais généraux n\'entre pas en stock.');
        // Charges saisies : loyer 800 DT, remboursement du capital d'un crédit 300 DT (hors résultat)
        $this->api('POST', '/api/expenses', ['categoryId' => $this->categories['Loyer'], 'label' => 'Loyer', 'date' => $this->today, 'amountExclTax' => 800_000]);
        $this->api('POST', '/api/expenses', ['categoryId' => $this->categories['Remboursement de crédit (capital)'], 'label' => 'Échéance prêt', 'date' => $this->today, 'amountExclTax' => 300_000]);

        $report = $this->api('GET', '/api/reports/month?month='.substr($this->today, 0, 7));

        self::assertSame(['collected' => 9_580, 'deductible' => 12_160 + 9_500, 'due' => 9_580 - 21_660], $report['vat']);
        $s = $report['incomeStatement'];
        self::assertSame(60_000 - 9_580, $s['revenueExclTax']);
        self::assertSame(40 * 14 * 32, $s['costOfGoodsSold']['total']);
        self::assertSame(50_420 - 17_920, $s['grossMargin']);
        self::assertSame(['Électricité, eau, gaz' => 50_000, 'Loyer' => 800_000, 'Timbres fiscaux' => 1_000], array_column($s['overhead'], 'amount', 'category'));
        self::assertSame(32_500 - 851_000, $s['result']);

        $espresso = self::byName($report['materialCost']['articles'], 'Expresso', 'article');
        self::assertSame(14 * 32, $espresso['recipeCost']);
        self::assertSame(1_261, $espresso['salePriceExclTax']);
        self::assertSame(40, $espresso['quantitySold']);
        self::assertSame(35.5, $report['materialCost']['rate']);
        self::assertSame(['Torréfaction du Sud', 'STEG'], array_column($report['purchasesBySupplier'], 'supplier'));
    }

    public function testMonthlyVatReturnByRateWithCarriedCreditAndZeroRatedAlert(): void
    {
        $lastMonth = (new \DateTimeImmutable('first day of last month'))->format('Y-m-d');
        // Le mois dernier : une charge avec 5 DT de TVA et aucune vente = crédit de TVA à reporter
        $entretien = $this->api('POST', '/api/expenses', ['categoryId' => $this->categories['Loyer'], 'label' => 'Entretien', 'date' => $lastMonth, 'amountExclTax' => 26_316, 'vat' => 5_000,
            'supplierName' => 'Entretien Pro', 'supplierTaxId' => '1234567A/M/A/000']);
        // La TVA ne se déduit qu'avec la facture (photo) et le matricule fiscal du fournisseur
        self::assertSame(0, $entretien['deductibleVat']);
        $path = tempnam(sys_get_temp_dir(), 'facture');
        file_put_contents($path, base64_decode(self::PNG, true));
        $this->client->request('POST', '/api/expenses/'.$entretien['id'].'/receipt', [], ['receipt' => new \Symfony\Component\HttpFoundation\File\UploadedFile($path, 'facture.png', null, null, true)], $this->headers());
        self::assertResponseIsSuccessful();
        self::assertSame(5_000, $this->decode()['deductibleVat']);
        // Ce mois : 40 expressos à 19 % (60 DT TTC) et 2 cappuccinos à 0 %
        $this->api('PATCH', '/api/articles/'.$this->articles['Cappuccino'], ['salePrice' => 1_500, 'vatRate' => 0]);
        $this->closure('1', 63_000, 63_000, 0, [['label' => 'Expresso', 'quantity' => 40, 'amount' => 60_000], ['label' => 'Cappuccino', 'quantity' => 2, 'amount' => 3_000]]);
        $this->api('PATCH', '/api/settings', ['taxRegime' => 'real']);
        self::assertResponseIsSuccessful();
        // Taux des ventes pas encore choisi : la page le demande
        self::assertContains('Choisissez le taux de TVA de vos ventes ci-dessus : les nouveaux articles le prendront.', $this->api('GET', '/api/reports/vat-return?month='.substr($this->today, 0, 7))['warnings']);
        $this->api('PATCH', '/api/settings', ['salesVatRate' => 19]);
        self::assertResponseIsSuccessful();

        $r = $this->api('GET', '/api/reports/vat-return?month='.substr($this->today, 0, 7));
        self::assertTrue($r['applicable']);
        self::assertSame([['rate' => 0, 'baseExclTax' => 3_000, 'vat' => 0, 'totalInclTax' => 3_000], ['rate' => 19, 'baseExclTax' => 50_420, 'vat' => 9_580, 'totalInclTax' => 60_000]], $r['byRate']);
        self::assertSame([9_580, 0, 5_000, 4_580, 0], [$r['collected'], $r['deductible'], $r['carriedCredit'], $r['toPay'], $r['creditToCarry']]);
        self::assertSame([['name' => 'Cappuccino', 'amount' => 3_000]], $r['zeroRated']);
        self::assertCount(1, $r['warnings']);

        // Régime forfaitaire : pas de déclaration mensuelle
        $this->api('PATCH', '/api/settings', ['taxRegime' => 'flat']);
        self::assertFalse($this->api('GET', '/api/reports/vat-return')['applicable']);
    }

    public function testMonthResultCountsSalariesEvenBeforeTheyArePaid(): void
    {
        $month = substr($this->today, 0, 7);
        $sami = $this->api('POST', '/api/employees', ['name' => 'Sami', 'monthlySalary' => 900_000])['id'];
        $this->api('POST', '/api/employees', ['name' => 'Amira', 'monthlySalary' => 600_000]);
        // Une avance de 150 DT ne s'ajoute pas au salaire prévu
        $this->api('POST', '/api/salary-payments', ['employeeId' => $sami, 'kind' => 'advance', 'amount' => 150_000, 'date' => $this->today, 'month' => $month]);
        self::assertResponseStatusCodeSame(201);

        $s = $this->api('GET', '/api/reports/month?month='.$month)['incomeStatement'];
        // Les salaires comptent à leur coût pour le café (brut + cotisations patronales), comme en comptabilité
        $cost = $s['salaries']['employerCost'];
        self::assertGreaterThan(1_500_000, $cost);
        self::assertSame(['Salaires' => $cost], array_column($s['overhead'], 'amount', 'category'));
        self::assertSame(['due' => 1_500_000, 'paid' => 150_000, 'pending' => 1_350_000, 'employerCost' => $cost], $s['salaries']);
        self::assertSame(-$cost, $s['result']);

        // Même chiffre dans la comptabilité : paie estimée du mois (pas encore clôturée)
        $ledger = $this->api('GET', '/api/accounting/ledger?from='.$month.'&to='.$month);
        $balance = array_column($ledger['balance'], 'balance', 'account');
        self::assertSame($cost, ($balance['640'] ?? 0) + ($balance['647'] ?? 0) + ($balance['661'] ?? 0));
        self::assertSame(-$cost, $ledger['statements']['income']['result']);
    }

    public function testOverheadInvoiceNeedsCategoryAndTotal(): void
    {
        $invoice = $this->upload('/api/invoices');
        $this->api('PUT', '/api/invoices/'.$invoice['id'], ['kind' => 'overhead', 'supplierId' => $this->supplierId, 'number' => 'X', 'issuedOn' => $this->today]);
        $response = $this->api('POST', '/api/invoices/'.$invoice['id'].'/validate');

        self::assertResponseStatusCodeSame(422);
        self::assertSame(['Choisissez la catégorie de charge (électricité, eau…).', 'Indiquez le total TTC de la facture.'], $response['errors']);
    }

    public function testRecurringExpensesAreGeneratedOncePerMonth(): void
    {
        $start = (new \DateTimeImmutable('first day of -2 months'))->format('Y-m-d');
        $this->api('POST', '/api/recurring-expenses', [
            'categoryId' => $this->categories['Loyer'], 'label' => 'Loyer du local', 'amountExclTax' => 800_000,
            'dayOfMonth' => 1, 'startsOn' => $start, 'paymentMethod' => 'transfer', 'paidAutomatically' => true,
        ]);
        self::assertResponseStatusCodeSame(201);

        $months = [];
        for ($i = 2; $i >= 0; --$i) {
            $month = (new \DateTimeImmutable("first day of -$i months"))->format('Y-m');
            $expenses = $this->api('GET', '/api/expenses?month='.$month);
            self::assertCount(1, $expenses, "Une seule charge en $month");
            $months[] = $expenses[0]['date'];
            self::assertSame('transfer', $expenses[0]['paymentMethod']);
        }
        self::assertSame((new \DateTimeImmutable('first day of this month'))->format('Y-m-d'), $months[2]);

        // Un mois généré garde son montant si le modèle change
        $id = $this->api('GET', '/api/recurring-expenses')[0]['id'];
        $this->api('PATCH', '/api/recurring-expenses/'.$id, ['amountExclTax' => 900_000]);
        self::assertSame(800_000, $this->api('GET', '/api/expenses')[0]['amountExclTax']);
    }

    public function testTreasuryBalancesScheduleAndCashControl(): void
    {
        $this->api('PUT', '/api/treasury/opening', ['cash' => 500_000, 'bank' => 2_000_000, 'startsOn' => (new \DateTimeImmutable('yesterday'))->format('Y-m-d')]);

        // Clôture : 60 DT dont 50 en espèces et 10 par carte ; 49 DT comptés dans le tiroir
        $closure = $this->closure('1', 60_000, 50_000, 10_000, [['label' => 'Expresso', 'quantity' => 40, 'amount' => 60_000]]);
        $closure = $this->api('POST', '/api/closures/'.$closure['id'].'/cash-count', ['countedCash' => 49_000]);
        self::assertSame(-1_000, $closure['cashGap']);

        // Facture payée en espèces à la livraison (TTC 77,160 DT), une autre à payer demain
        $paid = $this->goodsInvoice('F-1', 2, 32_000);
        $this->api('POST', '/api/invoices/'.$paid['id'].'/payment', ['paymentMethod' => 'cash']);
        $unpaid = $this->goodsInvoice('F-2', 1, 32_000, (new \DateTimeImmutable('tomorrow'))->format('Y-m-d'));

        // Dépôt de 30 DT d'espèces à la banque
        $this->api('POST', '/api/treasury/transfers', ['from' => 'cash', 'to' => 'bank', 'amount' => 30_000, 'label' => 'Dépôt espèces']);
        self::assertResponseStatusCodeSame(201);

        $t = $this->api('GET', '/api/treasury');
        self::assertSame(500_000 + 49_000 - 77_160 - 30_000, $t['balances']['cash']);
        self::assertSame(2_000_000 + 10_000 + 30_000, $t['balances']['bank']);
        self::assertSame([$unpaid['id']], array_column($t['schedule'], 'id'));
        self::assertFalse($t['schedule'][0]['overdue']);
        self::assertSame(-1_000, $t['cashGaps'][0]['gap']);

        self::assertCount(1, $this->api('GET', '/api/alerts')['paymentsDue']);
    }

    public function testTransferMustTouchAnAccount(): void
    {
        $response = $this->api('POST', '/api/treasury/transfers', ['amount' => 1_000, 'label' => 'x']);
        self::assertResponseStatusCodeSame(422);
        self::assertStringContainsString('caisse ou la banque', $response['errors'][0]);
    }

    public function testExportForTheAccountant(): void
    {
        $this->api('PATCH', '/api/suppliers/'.$this->supplierId, ['name' => '=HYPERLINK("http://x")']);
        $this->goodsInvoice('F-1', 2, 32_000);
        $this->closure('1', 60_000, 50_000, 10_000, [['label' => 'Expresso', 'quantity' => 40, 'amount' => 60_000]]);

        $this->rawGet('/api/exports/accounting?month='.substr($this->today, 0, 7));
        self::assertResponseIsSuccessful();
        self::assertResponseHeaderSame('Content-Type', 'application/zip');

        $path = tempnam(sys_get_temp_dir(), 'zip');
        file_put_contents($path, $this->client->getInternalResponse()->getContent());
        $zip = new \ZipArchive();
        self::assertTrue($zip->open($path));
        $names = [];
        for ($i = 0; $i < $zip->numFiles; ++$i) {
            $names[] = $zip->getNameIndex($i);
        }
        self::assertContains('journal-achats.csv', $names);
        self::assertContains('journal-ventes.csv', $names);
        self::assertContains('tva.csv', $names);
        self::assertCount(1, preg_grep('#^factures/.*_f-1_p1\.png$#', $names));

        $purchases = $zip->getFromName('journal-achats.csv');
        self::assertStringStartsWith("\u{FEFF}Date;Fournisseur", $purchases);
        self::assertStringContainsString(";64,000;12,160;1,000;77,160;", $purchases);
        self::assertStringContainsString("'=HYPERLINK", $purchases, 'Une formule lue sur un document doit être neutralisée.');
        self::assertStringContainsString(';60,000;9,580;50,420;50,000;10,000', $zip->getFromName('journal-ventes.csv'));
    }

    public function testGeneralLedgerIsBalancedAndExported(): void
    {
        $month = substr($this->today, 0, 7);
        // Facture de 2 kg à 32 DT HT, TVA 12,160, timbre 1 DT = 77,160 TTC, payée en espèces
        $invoice = $this->goodsInvoice('F-1', 2, 32_000);
        $this->api('POST', '/api/invoices/'.$invoice['id'].'/payment', ['paymentMethod' => 'cash']);
        // Ventes : 60 DT TTC dont 10 par carte, TVA 9,580
        $this->closure('1', 60_000, 50_000, 10_000, [['label' => 'Expresso', 'quantity' => 40, 'amount' => 60_000]]);
        // Loyer 800 DT payé par virement
        $this->api('POST', '/api/expenses', ['categoryId' => $this->categories['Loyer'], 'label' => 'Loyer', 'date' => $this->today, 'amountExclTax' => 800_000, 'paymentMethod' => 'transfer', 'paidOn' => $this->today]);

        $ledger = $this->api('GET', '/api/accounting/ledger?from='.$month.'&to='.$month);
        self::assertResponseIsSuccessful();
        self::assertSame($ledger['totals']['debit'], $ledger['totals']['credit'], 'Le total des débits doit égaler celui des crédits.');
        foreach ($ledger['entries'] as $entry) {
            self::assertSame(array_sum(array_column($entry['lines'], 'debit')), array_sum(array_column($entry['lines'], 'credit')), $entry['label']);
        }
        $balance = array_column($ledger['balance'], 'balance', 'account');
        self::assertSame(-(60_000 - 9_580), $balance['706']);
        self::assertSame(-9_580, $balance['43661']);
        self::assertSame(12_160, $balance['43662']);
        self::assertSame(64_000, $balance['607']);
        self::assertSame(1_000, $balance['663']);
        self::assertSame(800_000, $balance['6132']);
        self::assertSame(0, $balance['401'], 'Facture et loyer payés : plus rien dû aux fournisseurs.');
        self::assertSame(50_000 - 77_160, $balance['531']);
        self::assertSame(10_000 - 800_000, $balance['532']);

        $income = $ledger['statements']['income'];
        // La marchandise achetée et pas encore vendue reste en stock (37 / 6037) : elle ne pèse pas sur le résultat
        self::assertSame(-($balance['6037'] ?? 0), $balance['37'] ?? 0);
        self::assertGreaterThan(0, $balance['37'] ?? 0);
        self::assertSame(50_420 - 64_000 - 1_000 - 800_000 - ($balance['6037'] ?? 0), $income['result']);
        $sheet = $ledger['statements']['balanceSheet'];
        self::assertSame($sheet['totalAssets'], $sheet['totalLiabilities'], 'Le bilan doit être équilibré.');

        // Grand livre d'un seul compte
        self::assertCount(1, $this->api('GET', '/api/accounting/ledger?from='.$month.'&to='.$month.'&account=706')['entries']);

        $this->rawGet('/api/exports/ledger?from='.$month.'&to='.$month);
        self::assertResponseIsSuccessful();
        $path = tempnam(sys_get_temp_dir(), 'zip');
        file_put_contents($path, $this->client->getInternalResponse()->getContent());
        $zip = new \ZipArchive();
        self::assertTrue($zip->open($path));
        self::assertStringContainsString('706;"Ventes (restauration et boissons)";0,000;50,420;0,000;50,420', $zip->getFromName('3-balance-des-comptes.csv'));
        self::assertNotFalse($zip->getFromName('1-journal-des-ecritures.csv'));
        self::assertNotFalse($zip->getFromName('2-grand-livre.csv'));
        self::assertStringContainsString('Perte : ', $zip->getFromName('dossier-comptable.html'));
    }

    public function testOpeningTreasuryAndEarlierMonthsAreCarriedForward(): void
    {
        $lastMonth = (new \DateTimeImmutable('first day of last month'))->format('Y-m');
        $month = substr($this->today, 0, 7);
        $this->api('PUT', '/api/treasury/opening', ['cash' => 500_000, 'bank' => 3_000_000, 'startsOn' => $lastMonth.'-01']);
        // Loyer du mois dernier, payé par virement
        $this->api('POST', '/api/expenses', ['categoryId' => $this->categories['Loyer'], 'label' => 'Loyer', 'date' => $lastMonth.'-05', 'amountExclTax' => 800_000, 'paymentMethod' => 'transfer', 'paidOn' => $lastMonth.'-05']);

        $ledger = $this->api('GET', '/api/accounting/ledger?from='.$month.'&to='.$month);
        self::assertSame($ledger['totals']['debit'], $ledger['totals']['credit']);
        $opening = array_values(array_filter($ledger['entries'], static fn (array $e) => 'AN' === $e['journal']));
        self::assertCount(1, $opening, 'Une écriture d\'à-nouveaux au début du mois.');
        $balance = array_column($ledger['balance'], 'balance', 'account');
        self::assertSame(500_000, $balance['531'], 'La caisse de départ est reprise.');
        self::assertSame(3_000_000 - 800_000, $balance['532'], 'La banque reprend le départ et le loyer payé le mois dernier.');
        self::assertSame(-3_500_000, $balance['101']);
        $this->api('PATCH', '/api/settings', ['legalForm' => 'individual']);
        $personal = array_column($this->api('GET', '/api/accounting/ledger?from='.$month.'&to='.$month)['balance'], 'balance', 'account');
        self::assertSame(-3_500_000, $personal['108'], 'Personne physique : la trésorerie de départ est au compte de l\'exploitant.');
        self::assertArrayNotHasKey('101', $personal);
        self::assertSame(800_000, $balance['110'], 'Le résultat du mois dernier (perte du loyer) est reporté.');
        self::assertArrayNotHasKey('6132', $balance, 'Les charges du mois dernier ne sont pas comptées une seconde fois.');
        $sheet = $ledger['statements']['balanceSheet'];
        self::assertSame($sheet['totalAssets'], $sheet['totalLiabilities']);
        self::assertSame([], array_values(array_filter($ledger['warnings'], static fn (string $w) => str_contains($w, 'impossible') || str_contains($w, 'découvert'))));
        // Même trésorerie dans Banque et caisse et en comptabilité
        $t = $this->api('GET', '/api/treasury');
        self::assertSame($t['balances']['bank'], $balance['532']);
        self::assertSame($t['balances']['cash'], $balance['531']);
    }

    public function testImpossibleBalancesAreFlagged(): void
    {
        $month = substr($this->today, 0, 7);
        $invoice = $this->goodsInvoice('F-1', 2, 32_000);
        $this->api('POST', '/api/invoices/'.$invoice['id'].'/payment', ['paymentMethod' => 'cash']);

        $warnings = implode(' ', $this->api('GET', '/api/accounting/ledger?from='.$month.'&to='.$month)['warnings']);
        self::assertStringContainsString('la caisse est négative (77,160 DT)', $warnings);
    }

    public function testPayingTheStateSettlesItsAccountWithoutAnotherCharge(): void
    {
        $month = substr($this->today, 0, 7);
        $this->api('PUT', '/api/treasury/opening', ['cash' => 0, 'bank' => 2_000_000, 'startsOn' => (new \DateTimeImmutable('yesterday'))->format('Y-m-d')]);
        $this->api('POST', '/api/employees', ['name' => 'Sami', 'monthlySalary' => 1_000_000, 'hiredOn' => '2025-03-01']);
        $before = array_column($this->api('GET', '/api/accounting/ledger?from='.$month.'&to='.$month)['balance'], 'balance', 'account');
        self::assertLessThan(0, $before['453'], 'La paie estimée crée une dette envers la CNSS.');

        $paid = $this->api('POST', '/api/state-payments', ['kind' => 'cnss', 'amount' => 100_000, 'paymentMethod' => 'transfer', 'period' => 'trimestre 4']);
        self::assertResponseStatusCodeSame(201);
        self::assertStringContainsString('CNSS', $paid['label']);
        $ledger = $this->api('GET', '/api/accounting/ledger?from='.$month.'&to='.$month);
        $after = array_column($ledger['balance'], 'balance', 'account');
        self::assertSame($before['453'] + 100_000, $after['453'], 'Le paiement baisse la dette envers la CNSS.');
        self::assertSame($before['532'] - 100_000, $after['532']);
        self::assertSame($before['647'], $after['647'], 'Aucune charge sociale comptée en plus.');
        self::assertSame($ledger['totals']['debit'], $ledger['totals']['credit']);

        // Les catégories réservées ne se choisissent pas à la main ; salaires et charges sociales passent par la paie
        self::assertNotContains('Paiement à la CNSS', array_column($this->api('GET', '/api/expense-categories'), 'name'));
        $this->api('POST', '/api/expenses', ['categoryId' => $this->categories['Charges sociales'], 'label' => 'CNSS', 'date' => $this->today, 'amountExclTax' => 100_000]);
        self::assertResponseStatusCodeSame(422);
        $this->api('POST', '/api/expenses', ['categoryId' => $this->categories['Salaires'], 'label' => 'Salaire', 'date' => $this->today, 'amountExclTax' => 100_000]);
        self::assertResponseStatusCodeSame(422);
        $this->api('POST', '/api/state-payments', ['kind' => 'autre', 'amount' => 1_000]);
        self::assertResponseStatusCodeSame(422);
    }

    public function testAccountingDataIsIsolatedBetweenCafes(): void
    {
        $expense = $this->api('POST', '/api/expenses', ['categoryId' => $this->categories['Loyer'], 'label' => 'Loyer', 'amountExclTax' => 800_000]);
        $categoryId = $this->categories['Loyer'];

        $this->loginAs($this->createCafe('Autre café'));
        foreach ([['PATCH', '/api/expenses/'.$expense['id'], ['label' => 'x']], ['DELETE', '/api/expenses/'.$expense['id'], null],
            ['PATCH', '/api/expense-categories/'.$categoryId, ['accountCode' => '1']],
            ['POST', '/api/expenses', ['categoryId' => $categoryId, 'label' => 'x', 'amountExclTax' => 1]]] as [$method, $uri, $body]) {
            $this->api($method, $uri, $body);
            self::assertResponseStatusCodeSame(404, "$method $uri");
        }
        self::assertSame([], $this->api('GET', '/api/expenses'));
        self::assertSame(0, $this->api('GET', '/api/treasury')['balances']['total']);
    }

    private function goodsInvoice(string $number, int $kilos, int $price, ?string $dueDate = null): array
    {
        $invoice = $this->upload('/api/invoices');
        $ht = $kilos * $price;
        $this->api('PUT', '/api/invoices/'.$invoice['id'], [
            'supplierId' => $this->supplierId, 'number' => $number, 'issuedOn' => $this->today, 'dueDate' => $dueDate,
            'totalExclTax' => $ht, 'totalTax' => (int) round($ht * 0.19), 'stampDuty' => 1_000, 'totalInclTax' => $ht + (int) round($ht * 0.19) + 1_000,
            'lines' => [['designation' => 'Café grain 1 kg', 'quantity' => $kilos, 'unitPrice' => $price, 'total' => $ht, 'productId' => $this->products['Café en grain'], 'conversion' => 1000]],
        ]);
        $invoice = $this->api('POST', '/api/invoices/'.$invoice['id'].'/validate');
        self::assertResponseIsSuccessful();

        return $invoice;
    }

    public function testMenuMatrixAndTunisianCalendar(): void
    {
        $this->api('PATCH', '/api/articles/'.$this->articles['Cappuccino'], ['salePrice' => 2_500, 'vatRate' => 19]);
        $this->goodsInvoice('F-9', 2, 32_000);
        $this->closure('1', 65_000, 65_000, 0, [
            ['label' => 'Expresso', 'quantity' => 40, 'amount' => 60_000],
            ['label' => 'Cappuccino', 'quantity' => 2, 'amount' => 5_000],
        ]);

        $m = $this->api('GET', '/api/analytics/menu-matrix');
        self::assertResponseIsSuccessful();
        $rows = array_column($m['articles'], null, 'article');
        self::assertSame(40, $rows['Expresso']['quantitySold']);
        self::assertSame(1_261 - 14 * 32, $rows['Expresso']['margin']);
        // L'expresso fait l'essentiel des ventes ; le cappuccino, plus cher, rapporte plus par tasse mais se vend peu
        self::assertContains($rows['Expresso']['class'], ['star', 'plowhorse']);
        self::assertContains($rows['Cappuccino']['class'], ['puzzle', 'dog']);
        self::assertSame(2, array_sum($m['counts']));

        $c = $this->api('GET', '/api/analytics/calendar');
        self::assertResponseIsSuccessful();
        self::assertArrayHasKey('upcoming', $c);
        $events = \App\Service\Analytics\TunisianCalendar::events(2026);
        $byKey = array_column($events, null, 'key');
        self::assertSame(['2026-02-18', '2026-03-19'], [$byKey['ramadan']['from'], $byKey['ramadan']['to']]);
        self::assertSame(['2026-05-27', '2026-05-28'], [$byKey['idha']['from'], $byKey['idha']['to']]);
    }

    public function testExactMarginSharesWagesAndChargesBySales(): void
    {
        $past = (new \DateTimeImmutable('first day of last month'))->format('Y-m-d');
        $this->goodsInvoice('F-6', 2, 32_000);
        $c = $this->upload('/api/closures', 1, ['register' => '1', 'businessDate' => $past]);
        $this->api('PUT', '/api/closures/'.$c['id'], ['totalCollected' => 90_000, 'cashAmount' => 90_000, 'cardAmount' => 0, 'lines' => [
            ['label' => 'Expresso', 'quantity' => 40, 'amount' => 60_000], ['label' => 'Cappuccino', 'quantity' => 10, 'amount' => 30_000],
        ]]);
        $this->api('POST', '/api/closures/'.$c['id'].'/validate');
        self::assertResponseIsSuccessful();
        $this->api('POST', '/api/expenses', ['categoryId' => $this->categories['Loyer'], 'label' => 'Loyer', 'date' => $past, 'amountExclTax' => 9_000]);

        $r = $this->api('GET', '/api/reports/profit?month='.substr($past, 0, 7));
        self::assertResponseIsSuccessful();
        [$espresso, $cappuccino] = [self::byName($r['products'], 'Expresso'), self::byName($r['products'], 'Cappuccino')];
        // Chacun porte les charges à hauteur de ses ventes hors TVA
        self::assertEqualsWithDelta(9_000 * $espresso['revenueExclTax'] / $r['month']['revenueExclTax'], $espresso['otherCharges'], 1);
        self::assertEqualsWithDelta(9_000, $espresso['otherCharges'] + $cappuccino['otherCharges'], 1);
        // La somme des marges exactes est le gain du mois
        self::assertEqualsWithDelta($r['month']['result'], array_sum(array_column($r['products'], 'netMargin')), 2);
    }

    public function testProfitByProductDayFamilyAndAfterCharges(): void
    {
        $this->goodsInvoice('F-5', 2, 32_000);
        $this->closure('1', 60_000, 60_000, 0, [['label' => 'Expresso', 'quantity' => 40, 'amount' => 60_000]]);
        $this->api('POST', '/api/expenses', ['categoryId' => $this->categories['Loyer'], 'label' => 'Loyer', 'date' => $this->today, 'amountExclTax' => 10_000]);

        $r = $this->api('GET', '/api/reports/profit?month='.substr($this->today, 0, 7));
        self::assertResponseIsSuccessful();
        $espresso = self::byName($r['products'], 'Expresso');
        self::assertSame(50_420, $espresso['revenueExclTax']);
        self::assertSame(40 * 14 * 32, $espresso['cost']);
        self::assertSame(50_420 - 17_920, $espresso['margin']);
        self::assertSame('Boissons', $espresso['family']);
        self::assertSame([['family' => 'Boissons', 'revenueExclTax' => 50_420, 'cost' => 17_920, 'margin' => 32_500, 'marginRate' => 64.5, 'estimatedShare' => 0]], $r['families']);
        self::assertSame(1, $r['month']['openDays']);
        self::assertSame(32_500, $r['days'][0]['margin']);
        self::assertSame(10_000 + 1_000, $r['month']['charges']); // loyer + timbre de la facture
        self::assertSame(32_500 - 11_000, $r['month']['result']);
        // Mois en cours : les charges sont réparties sur les jours de vente attendus du mois, pas sur les seuls jours passés
        $expected = $r['month']['expectedOpenDays'];
        self::assertSame(intdiv(11_000, $expected), $r['month']['chargesPerDay']);
        self::assertSame(32_500 - intdiv(11_000, $expected), $r['days'][0]['afterCharges']);
        self::assertSame(32_500 * $expected - 11_000, $r['month']['projectedResult']);
        // Seul produit vendu : il porte toutes les charges des jours déjà vendus ; pas de salaire ici
        $share = (int) round(11_000 / $expected);
        self::assertSame([0, $share, 32_500 - $share], [$espresso['wages'], $espresso['otherCharges'], $espresso['netMargin']]);
        self::assertSame((int) round((32_500 - $share) / 40), $espresso['netPerSale']);
        self::assertSame(0.0, (float) $r['month']['estimatedShare']);
    }

    public function testProfitEstimatesProductsWithoutRecipe(): void
    {
        $this->api('PATCH', '/api/articles/'.$this->articles['Cappuccino'], ['salePrice' => 2_380, 'vatRate' => 19]);
        $this->goodsInvoice('F-6', 2, 32_000);
        // Une vente d'un produit sans recette : marge estimée au taux des produits connus, jamais 100 %
        $this->closure('1', 71_900, 71_900, 0, [
            ['label' => 'Expresso', 'quantity' => 40, 'amount' => 60_000],
            ['label' => 'Boisson mystère', 'quantity' => 5, 'amount' => 11_900],
        ]);
        $r = $this->api('GET', '/api/reports/profit?month='.substr($this->today, 0, 7));
        $mystery = self::byName($r['products'], 'Boisson mystère');
        self::assertTrue($mystery['estimated']);
        // Article créé à la validation, « À classer », sans recette : marge au taux des produits connus
        self::assertSame(11_900, $mystery['revenueExclTax']);
        self::assertSame((int) round(11_900 * (1 - (50_420 - 17_920) / 50_420)), $mystery['cost']);
        self::assertLessThan(100, $mystery['marginRate']);
        self::assertGreaterThan(0, $r['month']['estimatedShare']);
        self::assertNotEmpty($r['warnings']);
    }

    public function testWeeklyDecisionsSuggestAPriceAndAProductToPromote(): void
    {
        $this->api('PATCH', '/api/articles/'.$this->articles['Cappuccino'], ['salePrice' => 2_500, 'vatRate' => 19]);
        $this->goodsInvoice('F-8', 2, 32_000);
        $this->closure('1', 65_000, 65_000, 0, [
            ['label' => 'Expresso', 'quantity' => 40, 'amount' => 60_000],
            ['label' => 'Cappuccino', 'quantity' => 2, 'amount' => 5_000],
        ]);

        $d = $this->api('GET', '/api/analytics/decisions');
        self::assertResponseIsSuccessful();
        self::assertLessThanOrEqual(3, \count($d['decisions']));
        $byKind = array_column($d['decisions'], null, 'kind');
        // L'expresso : très vendu, peu rentable → 1,500 DT passe à 1,600 DT (+5 % arrondi à 100 millimes)
        self::assertSame('Passer Expresso de 1,500 DT à 1,600 DT', $byKind['price']['title']);
        // Première vente aujourd'hui : les 40 ventes comptent pour une semaine, pas pour 90 jours
        self::assertSame((int) round(40 * round(100 * 100 / 119)), $byKind['price']['gain']);
        self::assertSame('catalog', $byKind['price']['action']['screen']);
        // Les chiffres utilisés sont donnés, et une décision répondue n'est plus proposée
        self::assertContains('Prix actuel', array_column($byKind['price']['basis'], 'label'));
        $this->api('POST', '/api/analytics/decisions', ['key' => $byKind['price']['key'], 'status' => 'confirmed', 'title' => $byKind['price']['title']]);
        self::assertResponseIsSuccessful();
        $again = $this->api('GET', '/api/analytics/decisions');
        self::assertNotContains('price', array_column($again['decisions'], 'kind'));
        self::assertSame('confirmed', $again['answered'][0]['status']);
        // Le cappuccino : rentable, peu vendu → à mettre en avant
        self::assertSame('Mettre en avant Cappuccino', $byKind['menu']['title']);
        // Triées par gain
        $gains = array_column($d['decisions'], 'gain');
        $sorted = $gains;
        rsort($sorted);
        self::assertSame($sorted, $gains);
    }

    public function testTeamGoalsSuggestedValidatedAndSeenByTheStaff(): void
    {
        $owner = $this->api('GET', '/api/me');
        $weekAgo = (new \DateTimeImmutable($this->today))->modify('-7 days')->format('Y-m-d');
        $old = $this->upload('/api/closures', 1, ['register' => '1', 'businessDate' => $weekAgo]);
        $this->api('PUT', '/api/closures/'.$old['id'], ['totalCollected' => 30_000, 'cashAmount' => 30_000, 'cardAmount' => 0, 'lines' => [['label' => 'Expresso', 'quantity' => 20, 'amount' => 30_000]]]);
        $this->api('POST', '/api/closures/'.$old['id'].'/validate');
        self::assertResponseIsSuccessful();

        // L'analyse propose : la moyenne des mêmes jours
        $s = $this->api('GET', '/api/team-goals/suggest?period=day&date='.$this->today);
        self::assertResponseIsSuccessful();
        self::assertSame(['Expresso', 20, 1, 100, [20]], [$s['suggested']['items'][0]['name'], $s['suggested']['items'][0]['target'], $s['suggested']['items'][0]['rank'], $s['suggested']['items'][0]['share'], $s['suggested']['items'][0]['history']]);
        self::assertSame([], $s['others']);
        self::assertSame(30_000, $s['suggested']['revenueTarget']);
        self::assertNull($s['validated']);

        // Le gérant corrige et valide
        $v = $this->api('PUT', '/api/team-goals', ['period' => 'day', 'date' => $this->today, 'items' => [['name' => 'Expresso', 'target' => 25]], 'revenueTarget' => 40_000, 'note' => 'On pousse le café !']);
        self::assertResponseIsSuccessful();
        self::assertSame([25, 0, 25], [$v['items'][0]['target'], $v['items'][0]['sold'], $v['items'][0]['left']]);
        $this->api('PUT', '/api/team-goals', ['period' => 'week', 'date' => $this->today, 'items' => [['name' => 'Expresso', 'target' => 150]]]);
        self::assertResponseIsSuccessful();

        $this->closure('1', 15_000, 15_000, 0, [['label' => 'Expresso', 'quantity' => 10, 'amount' => 15_000]]);

        // Réparti entre les 2 serveurs du planning : même part, le reste au hasard, total exact
        foreach (['Sami', 'Amira'] as $n) {
            $id = $this->api('POST', '/api/employees', ['name' => $n])['id'];
            $this->api('POST', '/api/shifts', ['employeeId' => $id, 'date' => $this->today, 'start' => '07:00', 'end' => '15:00', 'post' => 'Serveur']);
            self::assertResponseIsSuccessful();
        }
        $split = $this->api('PUT', '/api/team-goals', ['period' => 'day', 'date' => $this->today, 'items' => [['name' => 'Expresso', 'target' => 25]], 'revenueTarget' => 40_000, 'note' => 'On pousse le café !', 'split' => true]);
        self::assertResponseIsSuccessful();
        self::assertCount(2, $split['shares']);
        $parts = array_map(static fn ($sh) => $sh['items'][0]['target'], $split['shares']);
        sort($parts);
        self::assertSame([12, 13], $parts);

        // Un serveur voit l'objectif et ce qui reste, sans les montants
        $cafe = static::getContainer()->get(\Doctrine\ORM\EntityManagerInterface::class)->getRepository(\App\Entity\User::class)->findOneBy(['email' => $owner['email']])->getCafe();
        $staff = new \App\Entity\User(sprintf('s-%s@example.test', bin2hex(random_bytes(4))), $cafe, \App\Enum\AccountRole::Employee);
        $staff->setPassword(static::getContainer()->get(\Symfony\Component\PasswordHasher\Hasher\UserPasswordHasherInterface::class)->hashPassword($staff, self::PASSWORD));
        $em = static::getContainer()->get(\Doctrine\ORM\EntityManagerInterface::class);
        $em->persist($staff);
        $em->flush();
        $this->loginAs($staff);
        $g = $this->api('GET', '/api/team-goals?date='.$this->today);
        self::assertResponseIsSuccessful();
        self::assertSame(['Expresso', 25, 10, 15, 40], [$g['day']['items'][0]['name'], $g['day']['items'][0]['target'], $g['day']['items'][0]['sold'], $g['day']['items'][0]['left'], $g['day']['progress']]);
        self::assertSame('On pousse le café !', $g['day']['note']);
        self::assertSame(150, $g['week']['items'][0]['target']);
        $this->api('PUT', '/api/team-goals', ['period' => 'day', 'items' => []]);
        self::assertResponseStatusCodeSame(403);
        $this->api('GET', '/api/team-goals/suggest');
        self::assertResponseStatusCodeSame(403);
    }

    public function testWithholdingOnRentTclAndTaxCalendar(): void
    {
        $month = substr($this->today, 0, 7);
        $this->api('PATCH', '/api/settings', ['taxRegime' => 'real', 'salesVatRate' => 19, 'legalForm' => 'individual', 'lastYearTax' => 3_000_000]);
        self::assertSame(10.0, (float) self::byName($this->api('GET', '/api/expense-categories'), 'Loyer')['withholdingRate']);
        // Loyer 800 DT payé par virement : 10 % retenus pour l'État, le bailleur reçoit 720 DT
        $rent = $this->api('POST', '/api/expenses', ['categoryId' => $this->categories['Loyer'], 'label' => 'Loyer', 'date' => $this->today, 'amountExclTax' => 800_000, 'paymentMethod' => 'transfer', 'paidOn' => $this->today]);
        self::assertSame([80_000, 720_000], [$rent['withholding'], $rent['amountPaid']]);
        $this->closure('1', 60_000, 60_000, 0, [['label' => 'Expresso', 'quantity' => 40, 'amount' => 60_000]]);

        $ledger = $this->api('GET', '/api/accounting/ledger?from='.$month.'&to='.$month);
        self::assertSame($ledger['totals']['debit'], $ledger['totals']['credit']);
        $lines = array_merge(...array_column($ledger['entries'], 'lines'));
        $credit = static fn (string $code) => array_sum(array_map(static fn ($l) => $l['account'] === $code ? $l['credit'] : 0, $lines));
        self::assertSame(80_000, $credit('432'));
        self::assertSame(120, $credit('437'), 'TCL : 0,2 % de 60 DT');

        $w = $this->api('GET', '/api/reports/withholding?month='.$month);
        self::assertResponseIsSuccessful();
        self::assertSame(80_000, $w['total']);
        self::assertSame(120, $w['tcl']['amount']);
        self::assertSame(['date' => (new \DateTimeImmutable($month.'-01'))->modify('+1 month')->format('Y-m-15')], $w['deadline']);
        $this->rawGet('/api/expenses/'.$rent['id'].'/withholding-certificate');
        self::assertResponseIsSuccessful();
        self::assertStringContainsString('80,000', (string) $this->client->getResponse()->getContent());

        $calendar = $this->api('GET', '/api/reports/tax-calendar');
        self::assertSame(900_000, $calendar['advances']['each']);
        self::assertSame([], $calendar['warnings']);
        self::assertContains('advance_tax', array_column($calendar['events'], 'kind'));
        self::assertContains('monthly', array_column($calendar['events'], 'kind'));
        // Sans retenue voulue : 0 % pour ce paiement
        $other = $this->api('POST', '/api/expenses', ['categoryId' => $this->categories['Loyer'], 'label' => 'Loyer dépôt', 'date' => $this->today, 'amountExclTax' => 100_000, 'withholdingRate' => null]);
        self::assertSame(0, $other['withholding']);
    }

    private function closure(string $register, int $total, ?int $cash, ?int $card, array $lines): array
    {
        $closure = $this->upload('/api/closures', 1, ['register' => $register, 'businessDate' => $this->today]);
        $this->api('PUT', '/api/closures/'.$closure['id'], ['totalCollected' => $total, 'cashAmount' => $cash, 'cardAmount' => $card, 'lines' => $lines]);
        $closure = $this->api('POST', '/api/closures/'.$closure['id'].'/validate');
        self::assertResponseIsSuccessful();

        return $closure;
    }

    private function stock(string $name): int
    {
        return self::byName($this->api('GET', '/api/stock')['products'], $name)['quantity'];
    }
}
