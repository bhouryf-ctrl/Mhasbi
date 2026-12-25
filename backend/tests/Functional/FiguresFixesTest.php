<?php

namespace App\Tests\Functional;

/**
 * Chiffres justes : ventes au poids à part, marges sans recette, mois de TVA déclaré verrouillé, familles de la carte.
 */
final class FiguresFixesTest extends ApiTestCase
{
    private array $articles;

    protected function setUp(): void
    {
        parent::setUp();
        $this->loginAs($this->createCafe());
        $this->articles = array_column($this->api('GET', '/api/articles'), 'id', 'name');
    }

    public function testWeighedSalesAreKeptApartFromPieces(): void
    {
        $cake = $this->api('POST', '/api/articles', ['name' => 'Gâteau au poids', 'salePrice' => 40_000, 'category' => 'Pâtisserie', 'soldByWeight' => true]);
        self::assertResponseStatusCodeSame(201);
        $yesterday = (new \DateTimeImmutable('today'))->modify('-1 day')->format('Y-m-d');
        // 1 kg de gâteau (1 000 g) et 2 expressos
        $this->closure($yesterday, 43_000, [
            ['label' => 'Gâteau au poids', 'quantity' => 1_000, 'amount' => 40_000],
            ['label' => 'Expresso', 'quantity' => 2, 'amount' => 3_000],
        ]);
        $sales = $this->api('GET', '/api/analytics/sales');
        $row = self::byName($sales['articles'], 'Gâteau au poids');
        self::assertTrue($row['weighed']);
        self::assertSame(1_000, $row['yearQuantity']);
        // Les pièces du mois ne comptent pas les grammes
        $month = array_values(array_filter($sales['months'], static fn ($m) => $m['month'] === substr($yesterday, 0, 7)))[0];
        self::assertSame(2, $month['quantity']);
        self::assertSame($cake['id'], $this->articles['Gâteau au poids'] ?? $cake['id']);
    }

    public function testMarginsWithoutAnyRecipeShowNoFalseLoss(): void
    {
        $this->closure((new \DateTimeImmutable('today'))->format('Y-m-d'), 11_900, [['label' => 'Boisson mystère', 'quantity' => 5, 'amount' => 11_900]]);
        $r = $this->api('GET', '/api/reports/profit?month='.(new \DateTimeImmutable('today'))->format('Y-m'));
        self::assertTrue($r['noRecipe']);
        self::assertNull($r['month']['productMargin']);
        self::assertNull($r['month']['result']);
        self::assertSame(['Boisson mystère'], $r['topWithoutRecipe']);
        self::assertStringContainsString('Ajoutez les recettes', $r['warnings'][0]);
    }

    public function testChangingAnArticleVatRateKeepsPastMonths(): void
    {
        $rates = fn (string $month): array => array_column($this->api('GET', '/api/reports/vat-return?month='.$month)['byRate'], 'totalInclTax', 'rate');
        $this->api('PATCH', '/api/settings', ['taxRegime' => 'real']);
        $url = '/api/articles/'.$this->articles['Expresso'];
        $this->api('PATCH', $url, ['salePrice' => 1_500, 'vatRate' => 0]);
        $past = (new \DateTimeImmutable('first day of last month'))->modify('+2 days');
        $today = new \DateTimeImmutable('today');
        $closure = $this->closure($past->format('Y-m-d'), 11_900, [['label' => 'Expresso', 'quantity' => 8, 'amount' => 11_900]]);
        $this->closure($today->format('Y-m-d'), 11_900, [['label' => 'Expresso', 'quantity' => 8, 'amount' => 11_900]]);

        // Taux oublié (0 %) : le renseigner complète aussi le mois passé pas encore déclaré
        $this->api('PATCH', $url, ['vatRate' => 7]);
        self::assertSame([[7 => 11_900], [7 => 11_900]], [$rates($past->format('Y-m')), $rates($today->format('Y-m'))]);

        // Le taux change : le mois en cours suit, le mois passé garde le sien
        $this->api('PATCH', $url, ['vatRate' => 19]);
        self::assertSame([[7 => 11_900], [19 => 11_900]], [$rates($past->format('Y-m')), $rates($today->format('Y-m'))]);

        // Une vente passée rouverte et corrigée garde le taux de l'époque
        $this->api('POST', '/api/closures/'.$closure['id'].'/reopen');
        $this->api('PUT', '/api/closures/'.$closure['id'], ['totalCollected' => 14_000, 'cashAmount' => 14_000, 'lines' => [['label' => 'Expresso', 'quantity' => 9, 'amount' => 14_000, 'articleId' => $this->articles['Expresso']]]]);
        $this->api('POST', '/api/closures/'.$closure['id'].'/validate', ['force' => true]);
        self::assertResponseIsSuccessful();
        self::assertSame([7 => 14_000], $rates($past->format('Y-m')));

        // Mois déclaré : rien ne bouge, même en passant par 0 %
        $this->api('POST', '/api/reports/vat-return/declare', ['month' => $past->format('Y-m')]);
        self::assertResponseStatusCodeSame(201);
        $this->api('PATCH', $url, ['vatRate' => 0]);
        $this->api('PATCH', '/api/settings', ['salesVatRate' => 19, 'applyVatToZero' => true]);
        self::assertSame([[7 => 14_000], [19 => 11_900]], [$rates($past->format('Y-m')), $rates($today->format('Y-m'))]);
    }

    public function testDeclaredVatMonthIsLocked(): void
    {
        $this->api('PATCH', '/api/settings', ['taxRegime' => 'real', 'salesVatRate' => 19]);
        $this->api('PATCH', '/api/articles/'.$this->articles['Expresso'], ['salePrice' => 1_500, 'vatRate' => 19]);
        $lastMonth = (new \DateTimeImmutable('first day of last month'))->modify('+2 days');
        $closure = $this->closure($lastMonth->format('Y-m-d'), 11_900, [['label' => 'Expresso', 'quantity' => 8, 'amount' => 11_900]]);
        $month = $lastMonth->format('Y-m');

        // Le mois en cours ne se déclare pas
        $this->api('POST', '/api/reports/vat-return/declare', ['month' => (new \DateTimeImmutable('today'))->format('Y-m')]);
        self::assertResponseStatusCodeSame(422);
        // Taux hors barème refusé
        $this->api('PATCH', '/api/articles/'.$this->articles['Expresso'], ['vatRate' => 91]);
        self::assertResponseStatusCodeSame(422);

        $declared = $this->api('POST', '/api/reports/vat-return/declare', ['month' => $month, 'reference' => 'DEP-2027-01']);
        self::assertResponseStatusCodeSame(201);
        self::assertSame(1_900, $declared['collected']);
        self::assertSame('DEP-2027-01', $declared['declared']['reference']);
        $this->api('POST', '/api/reports/vat-return/declare', ['month' => $month]);
        self::assertResponseStatusCodeSame(422);

        // Plus rien ne change dans ce mois : ni la vente, ni une charge à cette date
        $this->api('POST', '/api/closures/'.$closure['id'].'/reopen');
        self::assertResponseStatusCodeSame(422);
        self::assertStringContainsString('déjà déclarée', json_encode(json_decode((string) $this->client->getResponse()->getContent(), true), \JSON_UNESCAPED_UNICODE));
        $categories = array_column($this->api('GET', '/api/expense-categories'), 'id', 'name');
        $this->api('POST', '/api/expenses', ['categoryId' => $categories['Loyer'], 'label' => 'Loyer oublié', 'date' => $lastMonth->format('Y-m-d'), 'amountExclTax' => 10_000]);
        self::assertResponseStatusCodeSame(422);
        // La correction se note sur le mois en cours
        $this->api('POST', '/api/expenses', ['categoryId' => $categories['Loyer'], 'label' => 'Loyer oublié (régularisation)', 'amountExclTax' => 10_000]);
        self::assertResponseStatusCodeSame(201);
        self::assertSame(1_900, $this->api('GET', '/api/reports/vat-return?month='.$month)['collected']);
    }

    public function testTunisianCategoriesGoToTheRightFamily(): void
    {
        foreach (['Couscous' => 'Cuisine', 'Ojja' => 'Cuisine', 'Café gourmand' => 'Cuisine', 'Barbecue' => 'Cuisine', 'Cafés' => 'Boissons', 'Thés' => 'Boissons', 'Chicha' => 'Autres'] as $category => $family) {
            self::assertSame($family, \App\Service\Analytics\SalesTable::family($category), $category);
        }
    }

    private function closure(string $date, int $total, array $lines): array
    {
        $closure = $this->upload('/api/closures', 1, ['register' => '1', 'businessDate' => $date]);
        $this->api('PUT', '/api/closures/'.$closure['id'], ['totalCollected' => $total, 'cashAmount' => $total, 'cardAmount' => 0, 'lines' => $lines]);
        $closure = $this->api('POST', '/api/closures/'.$closure['id'].'/validate');
        self::assertResponseIsSuccessful();

        return $closure;
    }
}
