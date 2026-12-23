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
        $path = tempnam(sys_get_temp_dir(), 'csv');
        file_put_contents($path, $csv);
        $this->client->request('POST', '/api/analytics/import', [], ['file' => new UploadedFile($path, 'ventes.csv', 'text/csv', null, true)], $this->authServer());
        self::assertResponseStatusCodeSame(201);
        $result = json_decode((string) $this->client->getResponse()->getContent(), true);
        self::assertSame(4, $result['days']);
        self::assertSame(2, $result['created']);
        self::assertSame((52 * 20 + 20 * 15) * 1000, $result['revenue']);

        $data = $this->api('GET', '/api/analytics/sales');
        self::assertResponseIsSuccessful();
        self::assertSame((52 * 20 + 20 * 15) * 1000, $data['summary']['yearRevenue']);
        $cocktail = self::byName($data['articles'], 'Cocktail maison');
        self::assertSame('Bar', $cocktail['category']);
        self::assertSame(52, $cocktail['yearQuantity']);

        $goals = $data['goals'];
        self::assertSame(4, $goals['weeks']);
        self::assertSame(13, self::byName($goals['items'], 'Cocktail maison')['target']);
        self::assertSame(10, self::byName($goals['items'], 'Cocktail maison')['lastSameDay']);
        self::assertSame(5, self::byName($goals['items'], 'Salade niçoise')['target']);

        // Réimporter le même fichier remplace les journées (pas de doublon)
        $this->client->request('POST', '/api/analytics/import', [], ['file' => new UploadedFile($path, 'ventes.csv', 'text/csv', null, true)], $this->authServer());
        self::assertResponseStatusCodeSame(201);
        $data = $this->api('GET', '/api/analytics/sales');
        self::assertSame((52 * 20 + 20 * 15) * 1000, $data['summary']['yearRevenue']);
    }

    public function testImportRejectsFileWithoutColumns(): void
    {
        $this->loginAs($this->createCafe());
        $path = tempnam(sys_get_temp_dir(), 'csv');
        file_put_contents($path, "a;b\n1;2\n");
        $this->client->request('POST', '/api/analytics/import', [], ['file' => new UploadedFile($path, 'x.csv', 'text/csv', null, true)], $this->authServer());
        self::assertResponseStatusCodeSame(422);
    }
}
