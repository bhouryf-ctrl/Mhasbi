<?php

namespace App\Tests\Functional;

use Symfony\Component\HttpFoundation\File\UploadedFile;

/** Espace Analyses : import d'un historique (CSV), tendances par produit et objectifs du jour. */
final class AnalyticsTest extends ApiTestCase
{
    public function testImportThenTrendsAndGoals(): void
    {
        $this->loginAs($this->createCafe('Resto Test'));
        $today = new \DateTimeImmutable('today');
        // Les 4 mêmes jours des semaines passées : 10, 12, 14, 16 cocktails (moyenne 13) ; 5 salades chaque fois
        $csv = "Date;Produit;Catégorie;Quantité;Prix TTC\n";
        foreach ([1 => 10, 2 => 12, 3 => 14, 4 => 16] as $week => $qty) {
            $day = $today->modify(sprintf('-%d days', 7 * $week))->format('d/m/Y');
            $csv .= "$day;Cocktail maison;Bar;$qty;20,000\n$day;Salade niçoise;Entrées;5;15\n";
        }
        // Vendu une seule de ces 4 semaines : pas d'objectif (il gonflerait le total)
        $csv .= $today->modify('-7 days')->format('d/m/Y').";Tiramisu;Desserts;3;10\n";
        $path = tempnam(sys_get_temp_dir(), 'csv');
        file_put_contents($path, $csv);
        $this->client->request('POST', '/api/analytics/import', [], ['file' => new UploadedFile($path, 'ventes.csv', 'text/csv', null, true)], $this->authServer());
        self::assertResponseStatusCodeSame(201);
        $result = json_decode((string) $this->client->getResponse()->getContent(), true);
        self::assertSame(4, $result['days']);
        self::assertSame(3, $result['created']);
        self::assertSame((52 * 20 + 20 * 15 + 3 * 10) * 1000, $result['revenue']);

        $data = $this->api('GET', '/api/analytics/sales');
        self::assertResponseIsSuccessful();
        self::assertSame((52 * 20 + 20 * 15 + 3 * 10) * 1000, $data['summary']['yearRevenue']);
        $cocktail = self::byName($data['articles'], 'Cocktail maison');
        self::assertSame('Bar', $cocktail['category']);
        self::assertSame(52, $cocktail['yearQuantity']);

        $goals = $data['goals'];
        self::assertSame(4, $goals['weeks']);
        self::assertSame(13, self::byName($goals['items'], 'Cocktail maison')['target']);
        self::assertSame(10, self::byName($goals['items'], 'Cocktail maison')['lastSameDay']);
        self::assertSame(5, self::byName($goals['items'], 'Salade niçoise')['target']);
        self::assertNotContains('Tiramisu', array_column($goals['items'], 'name'));

        // Réimporter le même fichier remplace les journées (pas de doublon)
        $this->client->request('POST', '/api/analytics/import', [], ['file' => new UploadedFile($path, 'ventes.csv', 'text/csv', null, true)], $this->authServer());
        self::assertResponseStatusCodeSame(201);
        $data = $this->api('GET', '/api/analytics/sales');
        self::assertSame((52 * 20 + 20 * 15 + 3 * 10) * 1000, $data['summary']['yearRevenue']);
    }

    public function testImportRejectsFileWithoutColumns(): void
    {
        $this->loginAs($this->createCafe());
        $path = tempnam(sys_get_temp_dir(), 'csv');
        file_put_contents($path, "a;b\n1;2\n");
        $this->client->request('POST', '/api/analytics/import', [], ['file' => new UploadedFile($path, 'x.csv', 'text/csv', null, true)], $this->authServer());
        self::assertResponseStatusCodeSame(422);
    }

    public function testStockAndRecipesImport(): void
    {
        $this->loginAs($this->createCafe('Resto Stock'));
        $this->postFile('/api/analytics/import', "Date;Produit;Catégorie;Quantité;Prix TTC\n01/12/2026;Entrecôte frites;Viandes;2;80\n");
        self::assertResponseStatusCodeSame(201);
        $csv = "Produit;Unité;Stock;Prix d'achat;Seuil;Fournisseur;Article vendu;Quantité par vente\n"
            ."Entrecôte;kg;6;58;2;Boucherie Ennasr;Entrecôte frites;300\n"
            ."Frites surgelées;kg;10;6,5;3;;Entrecôte frites;200\n"
            ."Celtia BT;pièce;48;2,8;24;SFBT;Celtia;1\n";
        $result = $this->postFile('/api/analytics/stock-import', $csv);
        self::assertResponseStatusCodeSame(201);
        self::assertSame(3, $result['products']);
        self::assertSame(1, $result['articles']);
        self::assertSame(['Celtia'], $result['missing']);
        self::assertSame((int) round(6 * 58000 + 10 * 6500 + 48 * 2800), $result['value']);

        $stock = $this->api('GET', '/api/stock');
        $meat = self::byName($stock['products'], 'Entrecôte');
        self::assertSame(6000, $meat['quantity']);
        self::assertSame(2000, $meat['minThreshold']);
        self::assertSame(48, self::byName($stock['products'], 'Celtia BT')['quantity']);

        // Réimporter met à jour sans doublon : la recette est remplacée, le stock suit le fichier
        $result = $this->postFile('/api/analytics/stock-import', str_replace(';6;58;', ';4;58;', $csv));
        self::assertResponseStatusCodeSame(201);
        self::assertSame(0, $result['created']);
        self::assertSame(4000, self::byName($this->api('GET', '/api/stock')['products'], 'Entrecôte')['quantity']);
    }

    public function testOldHistoryAndSalesTables(): void
    {
        $this->loginAs($this->createCafe('Resto Test'));
        // Historique d'une année passée : les analyses s'arrêtent au dernier jour de vente
        $this->postFile('/api/analytics/import', "Date;Produit;Catégorie;Quantité;Prix TTC\n"
            ."03/03/2025;Ojja merguez;Plats;4;18\n03/03/2025;Celtia;Bières;10;7\n10/03/2025;Ojja merguez;Plats;2;18\n10/03/2025;Chicha;Divers;1;20\n");
        self::assertResponseStatusCodeSame(201);
        $data = $this->api('GET', '/api/analytics/sales');
        self::assertSame('2025-03-10', $data['asOf']);
        self::assertSame((6 * 18 + 10 * 7 + 20) * 1000, $data['summary']['yearRevenue']);

        $table = $this->api('GET', '/api/analytics/table?view=month');
        self::assertSame('2025-03-01', $table['columns'][0]['key']);
        self::assertCount(31, $table['columns']);
        self::assertSame(['Cuisine', 'Boissons', 'Autres'], array_column($table['groups'], 'family'));
        self::assertSame(6, $table['groups'][0]['categories'][0]['total']);
        self::assertSame([4, 2], [$table['groups'][0]['categories'][0]['items'][0]['values'][2], $table['groups'][0]['categories'][0]['items'][0]['values'][9]]);
        self::assertSame(3.0, (float) $table['groups'][0]['categories'][0]['average']);
        self::assertSame(72000, $table['revenue']['food'][2]);
        self::assertSame(50.7, (float) $table['revenue']['foodShare'][2]);

        // Tous les lundis de l'année : les deux lundis vendus, moyenne sur les jours vendus
        $mondays = $this->api('GET', '/api/analytics/table?view=weekday&weekday=1');
        self::assertCount(52, $mondays['columns']);
        self::assertSame(2, $mondays['revenue']['openColumns']);
        self::assertSame(99000, $mondays['revenue']['average']);

        $this->client->request('GET', '/api/analytics/table?view=year&format=csv', [], [], $this->authServer());
        self::assertResponseIsSuccessful();
        $csv = (string) $this->client->getResponse()->getContent();
        self::assertStringContainsString('Total Plats', $csv);
        self::assertStringContainsString('mars 25', $csv);
    }

    public function testCompareAndLevers(): void
    {
        $this->loginAs($this->createCafe('Resto Test'));
        // Mardi 3 mars : 4 ojjas + 10 Celtia ; mardi 10 mars : 2 ojjas + 12 Celtia ; mardi 24 février : 6 ojjas
        $this->postFile('/api/analytics/import', "Date;Produit;Catégorie;Quantité;Prix TTC\n"
            ."24/02/2026;Ojja merguez;Plats;6;18\n03/03/2026;Ojja merguez;Plats;4;18\n03/03/2026;Celtia;Bières;10;7\n10/03/2026;Ojja merguez;Plats;2;18\n10/03/2026;Celtia;Bières;12;7\n");
        self::assertResponseStatusCodeSame(201);

        $day = $this->api('GET', '/api/analytics/compare?period=day');
        self::assertSame('2026-03-10', $day['a']['from']);
        self::assertSame('2026-03-03', $day['b']['from']);
        self::assertSame([2 * 18000 + 12 * 7000, 4 * 18000 + 10 * 7000], [$day['a']['revenue'], $day['b']['revenue']]);
        $ojja = array_values(array_filter($day['products'], static fn ($p) => 'Ojja merguez' === $p['name']))[0];
        self::assertSame(-36000, $ojja['difference']);
        self::assertSame('Cuisine', $ojja['family']);

        // Moyenne des mardis précédents : 3 mars et 24 février (les semaines sans vente ne comptent pas)
        $avg = $this->api('GET', '/api/analytics/compare?period=day&against=average');
        self::assertSame((int) round((6 * 18000 + 4 * 18000 + 10 * 7000) / 2), $avg['b']['revenue']);

        $other = $this->api('GET', '/api/analytics/compare?period=day&against=date&other=2026-02-24');
        self::assertSame(6 * 18000, $other['b']['revenue']);

        // Mois en cours : 1er au 10 mars contre 1er au 10 février (rien)
        $month = $this->api('GET', '/api/analytics/compare?period=month');
        self::assertSame(['2026-03-01', '2026-03-10', '2026-02-01', '2026-02-10'], [$month['a']['from'], $month['a']['to'], $month['b']['from'], $month['b']['to']]);
        self::assertSame(0, $month['b']['revenue']);
        self::assertSame('day', $month['series']['unit']);
        self::assertSame(2 * 18000 + 12 * 7000, $month['series']['a'][9]);
        self::assertNull($day['series']);
        $year = $this->api('GET', '/api/analytics/compare?period=year');
        self::assertSame(['2026-01-01', '2025-01-01', '2025-03-10'], [$year['a']['from'], $year['b']['from'], $year['b']['to']]);

        $levers = $this->api('GET', '/api/analytics/levers');
        self::assertSame('2026-03-10', $levers['date']);
        self::assertContains('month', array_column($levers['levers'], 'kind'));

        $this->client->request('GET', '/api/analytics/compare?period=century', [], [], $this->authServer());
        self::assertResponseStatusCodeSame(422);
    }

    public function testTypesAndSeasons(): void
    {
        $this->loginAs($this->createCafe('Resto Saisons'));
        // Hiver : beaucoup de vin rouge ; été : beaucoup de rosé ; la salade se vend pareil
        $csv = "Date;Produit;Catégorie;Quantité;Prix TTC\n";
        foreach (['10/01/2026', '11/01/2026'] as $d) {
            $csv .= "$d;Magon rouge;Vins rouges;15;40\n$d;Gris rosé;Vins rosés;2;35\n$d;Salade méchouia;Entrées froides;5;12\n";
        }
        foreach (['10/07/2026', '11/07/2026'] as $d) {
            $csv .= "$d;Magon rouge;Vins rouges;2;40\n$d;Gris rosé;Vins rosés;14;35\n$d;Salade méchouia;Entrées froides;5;12\n";
        }
        $this->postFile('/api/analytics/import', $csv);
        self::assertResponseStatusCodeSame(201);

        $r = $this->api('GET', '/api/analytics/seasons');
        self::assertSame('2026-07-11', $r['to']);
        $byKey = array_column($r['seasons'], null, 'key');
        self::assertSame(2, $byKey['winter']['days']);
        self::assertSame(2, $byKey['summer']['days']);
        $types = array_column($r['types'], null, 'name');
        self::assertSame('winter', $types['Vins rouges']['peak']);
        self::assertSame('summer', $types['Vins rosés']['peak']);
        self::assertNull($types['Entrées froides']['peak']);
        self::assertSame('Cuisine', $types['Entrées froides']['family']);
        self::assertEquals(100.0, $types['Entrées froides']['familyShare']);
        self::assertSame((int) round(15 * 40000), $types['Vins rouges']['months'][0]);
        self::assertSame(['Gris rosé'], array_column($r['summer'], 'name'));
        self::assertSame(['Magon rouge'], array_column($r['winter'], 'name'));
        self::assertEquals(7.5, $r['winter'][0]['ratio']);
    }

    private function postFile(string $uri, string $content): array
    {
        $path = tempnam(sys_get_temp_dir(), 'csv');
        file_put_contents($path, $content);
        $this->client->request('POST', $uri, [], ['file' => new UploadedFile($path, 'fichier.csv', 'text/csv', null, true)], $this->authServer());

        return json_decode((string) $this->client->getResponse()->getContent(), true) ?? [];
    }
}
