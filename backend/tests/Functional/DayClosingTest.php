<?php

namespace App\Tests\Functional;

use App\Entity\User;

/** Clôture de la journée : état par service, calcul du tiroir, dépenses en espèces, réouverture, restants corrigés. */
final class DayClosingTest extends ApiTestCase
{
    private User $owner;
    /** @var array<string, int> */
    private array $articles;
    /** @var array<string, int> */
    private array $products;

    protected function setUp(): void
    {
        parent::setUp();
        $this->owner = $this->createCafe('Chez Clôture');
        $this->loginAs($this->owner);
        $this->articles = array_column($this->api('GET', '/api/articles'), 'id', 'name');
        $this->products = array_column($this->api('GET', '/api/products'), 'id', 'name');
        $this->api('PATCH', '/api/articles/'.$this->articles['Expresso'], ['salePrice' => 1_000]);
        $this->api('PATCH', '/api/settings', ['salesMode' => 'count']);
        $this->api('PUT', '/api/treasury/opening', ['cash' => 0, 'bank' => 0, 'startsOn' => date('Y-m-d', strtotime('-2 days'))]);
    }

    private function sales(string $service, int $quantity, array $more = []): array
    {
        return $this->api('POST', '/api/closures/count', ['register' => $service, 'lines' => [['articleId' => $this->articles['Expresso'], 'quantity' => $quantity]]] + $more);
    }

    private function finish(): array
    {
        return $this->api('GET', '/api/day/finish');
    }

    private function cash(): int
    {
        return $this->api('GET', '/api/treasury')['balances']['cash'];
    }

    private function stock(): int
    {
        return self::byName($this->api('GET', '/api/stock')['products'], 'Café en grain')['quantity'];
    }

    /** Un employé qui peut compter les ventes et les restants. */
    private function employee(): void
    {
        $email = sprintf('salarie-%s@example.test', bin2hex(random_bytes(4)));
        $created = $this->api('POST', '/api/accounts', ['name' => 'Amine', 'email' => $email, 'role' => 'employee']);
        self::assertResponseIsSuccessful();
        $this->api('PATCH', '/api/settings', ['salesCountAccounts' => [$created['account']['id']], 'staffHandover' => true]);
        self::assertResponseIsSuccessful();
        $em = static::getContainer()->get('doctrine')->getManager();
        $user = $em->getRepository(User::class)->find($created['account']['id']);
        $user->setPassword(static::getContainer()->get('security.user_password_hasher')->hashPassword($user, self::PASSWORD))->setMustChangePassword(false);
        $em->flush();
        $this->loginAs($user);
    }

    public function testEachServiceShowsItsStateAndTheDrawerSum(): void
    {
        $this->sales('Matin', 25);
        $day = $this->finish();
        $services = array_column($day['services'], null, 'label');
        self::assertSame([true, 25, 25_000, 'count'], [$services['Matin']['done'], $services['Matin']['items'], $services['Matin']['total'], $services['Matin']['kind']]);
        self::assertNotNull($services['Matin']['by']);
        self::assertFalse($services['Soir']['done']);
        self::assertFalse($day['closing']['closed']);

        $evening = $this->sales('Soir', 30, ['cardAmount' => 12_000]);
        $this->api('POST', '/api/closures/'.$evening['id'].'/cash-count', ['openingFloat' => 50_000]);
        $drawer = $this->finish()['drawers'][0];
        self::assertSame([50_000, [25_000, 30_000], 12_000, 93_000, null], [$drawer['float'], array_column($drawer['sales'], 'amount'), $drawer['card'], $drawer['expected'], $drawer['gap']]);
        $this->api('POST', '/api/closures/'.$evening['id'].'/cash-count', ['countedCash' => 90_000, 'openingFloat' => 50_000, 'reason' => 'monnaie']);
        $drawer = $this->finish()['drawers'][0];
        self::assertSame([93_000, 90_000, -3_000, 'monnaie'], [$drawer['expected'], $drawer['counted'], $drawer['gap'], $drawer['reason']]);
        $this->api('POST', '/api/closures/'.$evening['id'].'/cash-count', ['countedCash' => 90_000, 'reason' => 'autre']);
        self::assertResponseStatusCodeSame(422);
    }

    public function testCashExpenseLeavesTheDrawerOnce(): void
    {
        $sale = $this->sales('Soir', 50);
        // Payée en espèces sur la page Dépenses, avant le comptage
        $category = array_column($this->api('GET', '/api/expense-categories'), 'id', 'name')['Autres charges'];
        $paid = $this->api('POST', '/api/expenses', ['categoryId' => $category, 'label' => 'Pain', 'incurredOn' => date('Y-m-d'), 'amountExclTax' => 5_000, 'vat' => 0, 'paidOn' => date('Y-m-d'), 'paymentMethod' => 'cash']);
        self::assertResponseIsSuccessful();
        self::assertSame(45_000, $this->finish()['drawers'][0]['expected']);
        $counted = $this->api('POST', '/api/closures/'.$sale['id'].'/cash-count', ['countedCash' => 43_000, 'outs' => [['label' => 'Taxi', 'amount' => 2_000]]]);
        self::assertSame(0, $counted['cashGap']);
        $drawer = $this->finish()['drawers'][0];
        self::assertSame([43_000, ['Pain' => 5_000, 'Taxi (sortie de caisse)' => 2_000]], [$drawer['expected'], array_column($drawer['expenses'], 'amount', 'label')]);
        self::assertSame(43_000, $this->cash());

        // Dépense oubliée, ajoutée puis enlevée pendant la clôture
        $id = $this->api('POST', '/api/day/expense', ['label' => 'Glace', 'amount' => 1_000])['id'];
        $drawer = $this->finish()['drawers'][0];
        self::assertSame([42_000, 1_000], [$drawer['expected'], $drawer['gap']]);
        self::assertSame([true], array_column(array_filter($drawer['expenses'], static fn ($e) => 'Glace' === $e['label']), 'removable'));
        self::assertSame(43_000, $this->cash());
        $this->api('DELETE', '/api/day/expense/'.$id);
        self::assertResponseStatusCodeSame(204);
        self::assertSame(0, $this->finish()['drawers'][0]['gap']);
        $this->api('DELETE', '/api/day/expense/'.$paid['id']);
        self::assertResponseStatusCodeSame(422);

        // Payée après le comptage : l'argent est sorti ensuite, l'écart ne bouge pas ; recompter la prend en compte
        $late = $this->api('POST', '/api/expenses', ['categoryId' => $category, 'label' => 'Gaz', 'incurredOn' => date('Y-m-d'), 'amountExclTax' => 3_000, 'vat' => 0, 'paidOn' => date('Y-m-d'), 'paymentMethod' => 'cash']);
        self::assertSame([0, 40_000], [$this->finish()['drawers'][0]['gap'], $this->cash()]);
        self::assertSame(0, $this->api('POST', '/api/closures/'.$sale['id'].'/cash-count', ['countedCash' => 40_000])['cashGap']);
        self::assertSame(40_000, $this->cash());
        $this->api('DELETE', '/api/expenses/'.$late['id']);
        self::assertSame(-3_000, $this->finish()['drawers'][0]['gap']);

        // Supprimée sur la page Dépenses : l'attendu remonte
        $this->api('DELETE', '/api/expenses/'.$paid['id']);
        self::assertResponseIsSuccessful();
        self::assertSame(-8_000, $this->finish()['drawers'][0]['gap']);
    }

    public function testExpenseStaysInOneDrawerWhenTwoAreCounted(): void
    {
        $this->api('POST', '/api/day/expense', ['label' => 'Pain', 'amount' => 5_000]);
        $this->sales('Matin', 25, ['countedCash' => 20_000]);
        $this->sales('Soir', 30, ['countedCash' => 30_000]);
        self::assertSame([0, 0], array_column($this->finish()['drawers'], 'gap'));
        self::assertSame(50_000, $this->cash());
    }

    public function testClosedDayIsReopenedBeforeAnyCorrection(): void
    {
        $sale = $this->sales('Soir', 50);
        $this->api('POST', '/api/closures/'.$sale['id'].'/cash-count', ['countedCash' => 50_000]);
        $this->api('POST', '/api/day/close', ['taken' => 60_000]);
        self::assertResponseStatusCodeSame(422);
        $closing = $this->api('POST', '/api/day/close', ['taken' => 40_000]);
        self::assertSame([true, 40_000, 10_000], [$closing['closed'], $closing['taken'], $closing['kept']]);
        foreach ([['POST', '/api/closures/'.$sale['id'].'/reopen', []], ['POST', '/api/closures/'.$sale['id'].'/cash-count', ['countedCash' => 1]], ['DELETE', '/api/closures/'.$sale['id'], null],
            ['POST', '/api/closures/count', ['register' => 'Matin', 'lines' => [['articleId' => $this->articles['Expresso'], 'quantity' => 1]]]],
            ['POST', '/api/handover', ['service' => 'Soir', 'counts' => [['productId' => $this->products['Café en grain'], 'remaining' => 1]]]], ['POST', '/api/day/expense', ['label' => 'Pain', 'amount' => 1]]] as [$method, $uri, $body]) {
            self::assertStringContainsString('clôturée', $this->api($method, $uri, $body)['errors'][0] ?? '', $uri);
            self::assertResponseStatusCodeSame(422);
        }
        // Annulée tout de suite : le comptage du tiroir reste
        $this->api('POST', '/api/day/reopen', ['keepCount' => true]);
        self::assertSame(50_000, $this->finish()['drawers'][0]['counted']);
        // Rouverte plus tard : le tiroir est à recompter
        $this->api('POST', '/api/day/close');
        $this->api('POST', '/api/day/reopen');
        self::assertResponseIsSuccessful();
        self::assertNull($this->finish()['drawers'][0]['counted']);
        $this->api('POST', '/api/day/reopen');
        self::assertResponseStatusCodeSame(422);

        // Un autre établissement ne voit pas et ne rouvre pas cette clôture
        $this->api('POST', '/api/day/close');
        $this->loginAs($this->createCafe('Voisin'));
        self::assertFalse($this->api('GET', '/api/day/closing')['closed']);
        $this->api('POST', '/api/day/reopen');
        self::assertResponseStatusCodeSame(422);
    }

    /** Compté à midi puis le soir : l'argent resté dans le tiroir n'est pas un surplus. */
    public function testEveningDrawerAsksWhatWasLeftAtMidday(): void
    {
        $this->api('PATCH', '/api/settings', ['cashFloat' => 50_000]);
        $noon = $this->sales('Matin', 160);
        self::assertSame(0, $this->api('POST', '/api/closures/'.$noon['id'].'/cash-count', ['countedCash' => 210_000, 'openingFloat' => 50_000])['cashGap']);
        $evening = $this->sales('Soir', 100);
        $path = '/api/closures/'.$evening['id'].'/cash-count';
        $finish = $this->finish();
        self::assertSame([null, ['label' => 'Matin', 'counted' => 210_000]], array_column($finish['drawers'], 'before'));
        self::assertSame('Matin', array_column($finish['steps'], null, 'key')['cash']['drawerBefore']);
        self::assertSame('Matin', $this->api('GET', '/api/closures/'.$evening['id'])['drawerBefore']);
        // Sans dire ce qui est resté, l'écart serait faux : le comptage est refusé
        $this->api('POST', $path, ['countedCash' => 310_000]);
        self::assertResponseStatusCodeSame(422);

        // Tout est resté dans le tiroir
        $this->api('POST', $path, ['openingFloat' => 210_000]);
        $drawer = $this->finish()['drawers'][1];
        self::assertSame([null, 210_000, 310_000], [$drawer['before'], $drawer['float'], $drawer['expected']]);
        // Annulé : la question revient ; tiroir vidé à midi : zéro est une réponse
        $this->api('POST', $path, ['openingFloat' => null]);
        self::assertNotNull($this->finish()['drawers'][1]['before']);
        $this->api('POST', $path, ['openingFloat' => 0]);
        $drawer = $this->finish()['drawers'][1];
        self::assertSame([null, 0, 100_000], [$drawer['before'], $drawer['float'], $drawer['expected']]);

        self::assertSame(0, $this->api('POST', $path, ['countedCash' => 310_000, 'openingFloat' => 210_000])['cashGap']);
        self::assertSame(260_000, $this->cash());
    }

    public function testMoneyLeftIsTheNextStartingFloat(): void
    {
        $em = static::getContainer()->get('doctrine')->getManager();
        $cafe = $em->getRepository(User::class)->find($this->owner->getId())->getCafe();
        $em->persist(new \App\Entity\DayClosing($cafe, $cafe->businessDay()->modify('-1 day'), null, 100_000, 35_000));
        $em->flush();
        $this->sales('Soir', 10);
        self::assertSame([35_000, 45_000], [$this->finish()['drawers'][0]['float'], $this->finish()['drawers'][0]['expected']]);
    }

    public function testRegisterJournalAndZStayUntouchedByReopening(): void
    {
        $this->api('PATCH', '/api/settings', ['salesMode' => 'register']);
        $this->api('POST', '/api/till/sell', ['lines' => [['articleId' => $this->articles['Expresso'], 'quantity' => 2]], 'payment' => 'cash', 'received' => 2_000]);
        self::assertResponseStatusCodeSame(201);
        $entries = fn () => static::getContainer()->get('doctrine')->getManager()->getConnection()->fetchAllAssociative('SELECT * FROM fiscal_entry WHERE cafe_id = ? ORDER BY id', [$this->owner->getCafe()->getId()]);
        $before = $entries();
        self::assertNotSame([], $before);
        $this->api('POST', '/api/day/close');
        $this->api('POST', '/api/day/reopen');
        self::assertResponseIsSuccessful();
        self::assertSame($before, $entries());
    }

    public function testCountedServiceIsCorrectedInOneGo(): void
    {
        $sale = $this->sales('Soir', 50);
        $this->api('PATCH', '/api/articles/'.$this->articles['Expresso'], ['salePrice' => 2_000]);
        $stock = $this->stock();
        $fixed = $this->sales('Soir', 40, ['closureId' => $sale['id']]);
        self::assertResponseIsSuccessful();
        // Le prix du moment de la vente est gardé
        self::assertSame([$sale['id'], 40_000, 'validated'], [$fixed['id'], $fixed['totalCollected'], $fixed['status']]);
        self::assertSame($stock + 140, $this->stock());
        self::assertSame(40, $this->api('GET', '/api/closures/count-sheet')['recorded'][0]['lines'][0]['quantity']);
    }

    public function testEmployeeSeesNoFigureAndCannotReopen(): void
    {
        $sale = $this->sales('Soir', 50);
        $this->api('POST', '/api/day/close');
        $this->employee();
        $day = $this->finish();
        self::assertSame([[], true], [$day['drawers'], $day['closing']['closed']]);
        self::assertSame([null, []], [array_column($day['services'], 'total', 'label')['Soir'], array_column($day['services'], 'lines', 'label')['Soir']]);
        self::assertTrue($this->api('GET', '/api/day/closing')['closed']);
        foreach (['/api/day/reopen', '/api/day/close', '/api/day/expense'] as $uri) {
            $this->api('POST', $uri, []);
            self::assertResponseStatusCodeSame(403);
        }
        $this->sales('Soir', 10, ['closureId' => $sale['id']]);
        self::assertContains($this->client->getResponse()->getStatusCode(), [403, 422]);
    }

    public function testLeftoversAreCorrectedAndCancelled(): void
    {
        $coffee = $this->products['Café en grain'];
        $count = fn (string $service, array $counts, bool $replace = false) => $this->api('POST', '/api/handover', ['service' => $service, 'replace' => $replace, 'counts' => array_map(static fn ($c) => ['productId' => $coffee] + $c, $counts)]);
        $this->api('POST', '/api/inventory', ['date' => date('Y-m-d', strtotime('-1 day')), 'counts' => [['productId' => $coffee, 'counted' => 1_000]]]);
        // Casse seule, puis complétée par les restants
        $count('Matin', [['broken' => 100]]);
        $r = $count('Matin', [['broken' => 100, 'remaining' => 850]], true);
        self::assertSame([100, 850, -50], [$r['rows'][0]['broken'], $r['rows'][0]['remaining'], $r['rows'][0]['gap']]);
        self::assertSame(850, $this->stock());
        // Des ventes du soir sortent ensuite ; la correction du matin ne les efface pas
        $this->sales('Soir', 10);
        self::assertSame(710, $this->stock());
        $count('Matin', [['broken' => 50, 'remaining' => 900]], true);
        self::assertSame(760, $this->stock());
        $recorded = $this->api('GET', '/api/handover')['recorded'];
        self::assertSame([['Matin', true, 50, 900]], array_map(static fn ($h) => [$h['service'], $h['counted'], $h['rows'][0]['broken'], $h['rows'][0]['remaining']], $recorded));
        self::assertSame(-50, $recorded[0]['rows'][0]['gap']);
        // Le soir est compté : corriger le matin ne change plus le stock trouvé le soir
        $count('Soir', [['remaining' => 740]]);
        $count('Matin', [['remaining' => 870]], true);
        self::assertSame(740, $this->stock());
        // Annulés : le stock revient à ce que les ventes laissent
        $count('Soir', [], true);
        self::assertSame(730, $this->stock());
        $count('Matin', [], true);
        self::assertSame(860, $this->stock());
        self::assertSame([], $this->api('GET', '/api/handover')['recorded']);
        // Le salarié ne lit jamais l'écart
        $count('Matin', [['remaining' => 800]]);
        $this->employee();
        self::assertArrayNotHasKey('gap', $this->api('GET', '/api/handover')['recorded'][0]['rows'][0]);
    }
}
