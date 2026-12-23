<?php

namespace App\Tests\Functional;

/**
 * Contrôle anti-fuite de bout en bout : facture, passations et clôture d'un service, puis les écrans.
 */
final class LeakTest extends ApiTestCase
{
    private function admin(): \App\Entity\User
    {
        $container = static::getContainer();
        $admin = new \App\Entity\User(sprintf('admin-%s@example.test', bin2hex(random_bytes(4))), null);
        $admin->setPassword($container->get(\Symfony\Component\PasswordHasher\Hasher\UserPasswordHasherInterface::class)->hashPassword($admin, self::PASSWORD));
        $em = $container->get(\Doctrine\ORM\EntityManagerInterface::class);
        $em->persist($admin);
        $em->flush();

        return $admin;
    }

    private array $products;
    private int $cafeId;

    protected function setUp(): void
    {
        parent::setUp();
        $owner = $this->createCafe('Café Anti-fuite');
        $this->cafeId = $owner->getCafe()->getId();
        $this->loginAs($owner);
        $this->products = array_column($this->api('GET', '/api/products'), 'id', 'name');
    }

    public function testNothingCountedIsNotShownAsNoLeak(): void
    {
        $page = $this->api('GET', '/api/leaks?period=month');
        self::assertResponseIsSuccessful();
        self::assertFalse($page['hero']['stockMeasured'], 'Sans comptage, la fuite n\'est pas mesurée : pas de « 0 DT ».');
        self::assertSame('none', $page['reliability']['level']);
        foreach ($page['heatmap']['cells'] as $cell) {
            self::assertNotSame('normal', $cell['status']);
        }
    }

    public function testServiceGapIsDetectedAndExplained(): void
    {
        $coffee = $this->products['Café en grain'];
        $supplier = $this->api('POST', '/api/suppliers', ['name' => 'Torréfaction du Sud', 'taxId' => '1234567/A/M/000'])['id'];
        $invoice = $this->upload('/api/invoices');
        $this->api('PUT', '/api/invoices/'.$invoice['id'], [
            'supplierId' => $supplier, 'number' => 'F-1', 'issuedOn' => '2026-12-01',
            'totalExclTax' => 64_000, 'totalTax' => 12_160, 'stampDuty' => 1_000, 'totalInclTax' => 77_160,
            'lines' => [['designation' => 'Café grain 1 kg', 'quantity' => 2, 'unit' => 'u', 'unitPrice' => 32_000, 'total' => 64_000, 'productId' => $coffee, 'conversion' => 1000]],
        ]);
        $this->api('POST', '/api/invoices/'.$invoice['id'].'/validate');
        self::assertResponseIsSuccessful();

        // Passation du matin : tout le café est là (aucun écart, mais le comptage est gardé)
        $this->api('POST', '/api/handover', ['date' => '2026-12-01', 'service' => 'Matin', 'counts' => [['productId' => $coffee, 'remaining' => 2000]]]);
        self::assertResponseIsSuccessful();

        // Service du soir : 40 expressos à 14 g = 560 g attendus, 1 DT manque en caisse
        $closure = $this->upload('/api/closures', 1, ['register' => 'Soir', 'businessDate' => '2026-12-01']);
        $this->api('PUT', '/api/closures/'.$closure['id'], ['totalCollected' => 60_000, 'lines' => [['label' => 'Expresso', 'quantity' => 40, 'amount' => 60_000]]]);
        $this->api('POST', '/api/closures/'.$closure['id'].'/validate');
        self::assertResponseIsSuccessful();
        $this->api('POST', '/api/closures/'.$closure['id'].'/cash-count', ['countedCash' => 59_000]);
        self::assertResponseIsSuccessful();

        // Passation du soir : il manque 100 g de plus que ce que les ventes expliquent
        $handover = $this->api('POST', '/api/handover', ['date' => '2026-12-01', 'service' => 'Soir', 'counts' => [['productId' => $coffee, 'remaining' => 2000 - 560 - 100]]]);
        self::assertResponseIsSuccessful();
        self::assertSame(['status' => 'leak', 'expected' => 560, 'real' => 660, 'gap' => 100, 'gapPct' => 17.9, 'gapValue' => 3200, 'incomplete' => null], $handover['rows'][0]['leak']);

        $page = $this->api('GET', '/api/leaks?period=day&date=2026-12-01');
        self::assertResponseIsSuccessful();
        self::assertSame(['total' => 4200, 'stock' => 3200, 'money' => 1000], array_intersect_key($page['hero'], ['total' => 0, 'stock' => 0, 'money' => 0]));
        self::assertSame('Café en grain', $page['top'][0]['product']);
        self::assertSame('leak', $page['top'][0]['status']);
        self::assertSame(['Matin', 'Soir'], $page['services']);
        self::assertCount(7, $page['heatmap']['days']);
        $cell = array_values(array_filter($page['heatmap']['cells'], static fn ($c) => '2026-12-01' === $c['day'] && 'Soir' === $c['service']))[0];
        self::assertSame([4200, 'leak'], [$cell['value'], $cell['status']]);
        self::assertSame(['leak', 'watch'], [$cell['stockStatus'], $cell['cashStatus']]);
        self::assertTrue($page['hero']['stockMeasured']);
        self::assertStringContainsString('Café en grain', $page['insights'][0]);
        self::assertContains('Il manque 1,000 DT en caisse sur 1 clôture.', $page['insights']);
        // Le matin n'a pas de comptage avant lui : la période est signalée, pas inventée
        self::assertSame('Pas de comptage au début de la période', $page['reliability']['reasons'][0]['reason']);

        // Filtre « Soir » seulement
        $soir = $this->api('GET', '/api/leaks?period=service&date=2026-12-01&service=Soir');
        self::assertSame(4200, $soir['hero']['total']);
        self::assertSame(100, $soir['reliability']['score']);

        $ticket = $this->api('GET', '/api/leaks/service?date=2026-12-01&service=Soir');
        self::assertSame([100, 3200, 1000, 4200, 'leak'], [$ticket['products'][0]['gap'], $ticket['stock'], $ticket['cash'], $ticket['total'], $ticket['status']]);

        $detail = $this->api('GET', '/api/leaks/products/'.$coffee.'?date=2026-12-01');
        self::assertSame([['day' => '2026-12-01', 'expected' => 560, 'real' => 660, 'losses' => 0]], $detail['series']);
        self::assertSame(['Expresso', 100.0], [$detail['articles'][0]['article'], (float) $detail['articles'][0]['share']]);

        // Tolérance relevée à 10 % : l'écart de 17,9 % reste « à surveiller »
        $this->api('PUT', '/api/leaks/products/'.$coffee.'/tolerance', ['tolerance' => 10]);
        self::assertResponseIsSuccessful();
        self::assertSame('watch', $this->api('GET', '/api/leaks/service?date=2026-12-01&service=Soir')['products'][0]['status']);
        $this->api('PUT', '/api/leaks/products/'.$coffee.'/tolerance', ['tolerance' => 80]);
        self::assertResponseStatusCodeSame(422);

        $team = $this->api('GET', '/api/leaks/team?date=2026-12-01');
        self::assertResponseIsSuccessful();
        self::assertSame(\App\Controller\Api\LeakController::TEAM_NOTE, $team['note']);

        $summary = $this->api('GET', '/api/summary?date=2026-12-01');
        self::assertSame(4200, $summary['leak']['total']);
        self::assertStringContainsString('Fuite estimée du jour : 4,200 DT', $summary['text']);
    }

    public function testPlansLockTheService(): void
    {
        $this->loginAs($this->admin());
        $this->api('PATCH', '/api/admin/cafes/'.$this->cafeId, ['plan' => 'essentiel', 'planEndsOn' => (new \DateTimeImmutable('+30 days'))->format('Y-m-d')]);
        self::assertResponseIsSuccessful();
        $owner = static::getContainer()->get(\Doctrine\ORM\EntityManagerInterface::class)->getRepository(\App\Entity\User::class)->findOneBy(['cafe' => $this->cafeId]);
        $this->loginAs($owner);
        $this->api('GET', '/api/leaks');
        self::assertResponseStatusCodeSame(403);
        self::assertNull($this->api('GET', '/api/summary')['leak']);

        $this->loginAs($this->admin());
        $this->api('PATCH', '/api/admin/cafes/'.$this->cafeId, ['plan' => 'pro']);
        $this->loginAs($owner);
        $this->api('GET', '/api/leaks');
        self::assertResponseIsSuccessful();
        // Vue par équipe et alertes : formule Premium
        $this->api('GET', '/api/leaks/team');
        self::assertResponseStatusCodeSame(403);
        self::assertSame([], $this->api('GET', '/api/alerts')['leaks']);
    }
}
