<?php

namespace App\Tests\Functional;

final class TillTest extends ApiTestCase
{
    public function testSalesModeHidesOtherModesAndTillRecordsTheDaySale(): void
    {
        $owner = $this->createCafe('Café de la Gare');
        $this->loginAs($owner);
        $articles = array_column($this->api('GET', '/api/articles'), 'id', 'name');
        $this->api('PATCH', '/api/articles/'.$articles['Expresso'], ['salePrice' => 1_500]);
        $this->api('PATCH', '/api/articles/'.$articles['Cappuccino'], ['salePrice' => 3_000]);
        $milkBefore = self::byName($this->api('GET', '/api/products'), 'Lait')['quantity'];

        // Pas encore de mode choisi : rien n'est masqué
        $settings = $this->api('GET', '/api/me');
        self::assertNull($settings['salesMode']);
        self::assertSame(['count' => true, 'tables' => true, 'register' => true, 'room' => true, 'ticket' => true], $settings['salesModes']);
        self::assertTrue($settings['features']['sales_count']);
        self::assertTrue($settings['features']['express_order']);

        // Mode inconnu refusé
        $this->api('PATCH', '/api/settings', ['salesMode' => 'abc']);
        self::assertResponseStatusCodeSame(422);

        // Mode « Caisse » : le comptage et les tables sont masqués, sans être proposés comme « à débloquer »
        $this->api('PATCH', '/api/settings', ['salesMode' => 'register']);
        self::assertResponseIsSuccessful();
        $me = $this->api('GET', '/api/me');
        self::assertSame('register', $me['salesMode']);
        self::assertSame([true, false, false], [$me['features']['register'], $me['features']['sales_count'], $me['features']['express_order']]);
        self::assertNotContains('sales_count', $me['lockedFeatures']);
        $this->api('GET', '/api/closures/count-sheet');
        self::assertResponseStatusCodeSame(403);
        $this->api('GET', '/api/orders');
        self::assertResponseStatusCodeSame(403);

        // Un employé vend : prix de la carte, monnaie rendue, ticket numéroté
        $created = $this->api('POST', '/api/accounts', ['email' => 'nour@example.test', 'name' => 'Nour', 'role' => 'employee']);
        $this->logout();
        $token = $this->api('POST', '/api/login', ['email' => 'nour@example.test', 'password' => $created['temporaryPassword']])['token'];
        $this->useToken($token);
        $this->api('PATCH', '/api/me', ['currentPassword' => $created['temporaryPassword'], 'newPassword' => $created['temporaryPassword'].'-perso']);

        $till = $this->api('GET', '/api/till');
        self::assertResponseIsSuccessful();
        self::assertFalse($till['canCancel']);
        self::assertSame(1_500, self::byName($till['articles'], 'Expresso')['salePrice']);

        $first = $this->api('POST', '/api/till/sell', ['lines' => [
            ['articleId' => $articles['Cappuccino'], 'quantity' => 2, 'price' => 1],
            ['articleId' => $articles['Expresso'], 'quantity' => 1],
        ], 'payment' => 'cash', 'received' => 10_000]);
        self::assertResponseStatusCodeSame(201);
        self::assertSame(['000001', 7_500, 2_500, 'Nour'], [$first['number'], $first['total'], $first['change'], $first['seller']]);

        // Somme reçue trop petite : refusée
        $this->api('POST', '/api/till/sell', ['lines' => [['articleId' => $articles['Expresso'], 'quantity' => 2]], 'payment' => 'cash', 'received' => 2_000]);
        self::assertResponseStatusCodeSame(422);

        $second = $this->api('POST', '/api/till/sell', ['lines' => [['articleId' => $articles['Expresso'], 'quantity' => 2]], 'payment' => 'card']);
        self::assertSame(['000002', 3_000, null], [$second['number'], $second['total'], $second['change']]);

        // L'employé compte le tiroir sans connaître d'avance les espèces attendues
        self::assertSame(['count' => 2], $this->api('GET', '/api/till')['totals']);
        $this->loginAs($owner);
        $till = $this->api('GET', '/api/till');
        self::assertSame(['count' => 2, 'total' => 10_500, 'cash' => 7_500, 'card' => 3_000, 'd17' => 0, 'credit' => 0], $till['totals']);
        $this->useToken($token);

        // Ticket imprimable
        $this->rawGet('/api/till/tickets/'.$first['id'].'/ticket');
        self::assertResponseIsSuccessful();
        self::assertStringContainsString('000001', (string) $this->client->getResponse()->getContent());

        // L'employé ne peut pas annuler
        $this->api('POST', '/api/till/tickets/'.$first['id'].'/cancel');
        self::assertResponseStatusCodeSame(403);

        // Vente du jour « Caisse » validée : le stock a baissé (lait des cappuccinos)
        $this->loginAs($owner);
        $sales = array_values(array_filter($this->api('GET', '/api/closures'), static fn ($c) => 'Caisse' === $c['register']));
        self::assertCount(1, $sales);
        $sale = $this->api('GET', '/api/closures/'.$sales[0]['id']);
        self::assertSame([10_500, 7_500, 3_000], [$sale['totalCollected'], $sale['cashAmount'], $sale['cardAmount']]);
        self::assertLessThan($milkBefore, self::byName($this->api('GET', '/api/products'), 'Lait')['quantity']);

        // Le gérant ou le propriétaire annule un ticket : la vente du jour est recalculée
        $cancelled = $this->api('POST', '/api/till/tickets/'.$first['id'].'/cancel', ['reason' => 'Erreur de saisie']);
        self::assertTrue($cancelled['cancelled']);
        self::assertSame(3_000, $this->api('GET', '/api/closures/'.$sales[0]['id'])['totalCollected']);
        self::assertSame(['count' => 1, 'total' => 3_000, 'cash' => 0, 'card' => 3_000, 'd17' => 0, 'credit' => 0], $this->api('GET', '/api/till')['totals']);

        // Paiement corrigé
        self::assertSame('cash', $this->api('POST', '/api/till/tickets/'.$second['id'].'/payment', ['payment' => 'cash'])['payment']);
        self::assertSame(3_000, $this->api('GET', '/api/closures/'.$sales[0]['id'])['cashAmount']);

        // Retour au comptage : la caisse se ferme
        $this->api('PATCH', '/api/settings', ['salesMode' => 'count']);
        $this->api('GET', '/api/till');
        self::assertResponseStatusCodeSame(403);
        $sheet = $this->api('GET', '/api/closures/count-sheet');
        self::assertResponseIsSuccessful();
        // Ce qui est sorti par la caisse aujourd'hui est repris dans le comptage
        $sold = array_column($this->api('GET', '/api/closures/'.$sales[0]['id'])['lines'], 'quantity', 'label');
        self::assertSame($sold, array_column($sheet['tillSales'], 'quantity', 'article'));
        self::assertNotEmpty($sheet['tillSales']);
        $this->api('PATCH', '/api/settings', ['salesMode' => '']);
        self::assertNull($this->api('GET', '/api/me')['salesMode']);
    }

    public function testTicketsAreIsolatedBetweenCafes(): void
    {
        $owner = $this->createCafe('Café A');
        $this->loginAs($owner);
        $articles = array_column($this->api('GET', '/api/articles'), 'id', 'name');
        $this->api('PATCH', '/api/articles/'.$articles['Expresso'], ['salePrice' => 1_500]);
        $ticket = $this->api('POST', '/api/till/sell', ['lines' => [['articleId' => $articles['Expresso'], 'quantity' => 1]], 'payment' => 'cash']);
        self::assertResponseStatusCodeSame(201);

        $other = $this->createCafe('Café B', 'b@example.test');
        $this->loginAs($other);
        $this->api('POST', '/api/till/tickets/'.$ticket['id'].'/cancel');
        self::assertResponseStatusCodeSame(404);
        // Article d'un autre établissement : refusé
        $this->api('POST', '/api/till/sell', ['lines' => [['articleId' => $articles['Expresso'], 'quantity' => 1]], 'payment' => 'cash']);
        self::assertResponseStatusCodeSame(422);
    }

    public function testOnlyTheManagerChangesThePaymentOfSomeoneElsesOrAnOldTicket(): void
    {
        $owner = $this->createCafe('Café du Pont');
        $this->loginAs($owner);
        $this->api('PATCH', '/api/settings', ['salesMode' => 'register']);
        $articles = array_column($this->api('GET', '/api/articles'), 'id', 'name');
        $this->api('PATCH', '/api/articles/'.$articles['Expresso'], ['salePrice' => 1_500]);
        $ownerTicket = $this->api('POST', '/api/till/sell', ['lines' => [['articleId' => $articles['Expresso'], 'quantity' => 1]], 'payment' => 'cash']);
        $created = $this->api('POST', '/api/accounts', ['email' => 'sami@example.test', 'name' => 'Sami', 'role' => 'employee']);
        $this->logout();
        $this->useToken($this->api('POST', '/api/login', ['email' => 'sami@example.test', 'password' => $created['temporaryPassword']])['token']);
        $this->api('PATCH', '/api/me', ['currentPassword' => $created['temporaryPassword'], 'newPassword' => $created['temporaryPassword'].'-perso']);

        // Le ticket d'un autre : refusé
        $this->api('POST', '/api/till/tickets/'.$ownerTicket['id'].'/payment', ['payment' => 'card']);
        self::assertResponseStatusCodeSame(422);

        // Son propre ticket du jour : accepté, et le changement est noté
        $mine = $this->api('POST', '/api/till/sell', ['lines' => [['articleId' => $articles['Expresso'], 'quantity' => 1]], 'payment' => 'cash']);
        $changed = $this->api('POST', '/api/till/tickets/'.$mine['id'].'/payment', ['payment' => 'card']);
        self::assertSame('card', $changed['payment']);
        self::assertStringStartsWith('espèces → carte par Sami', $changed['paymentChange']);

        // Un ticket d'hier : seul le gérant peut le corriger
        $em = static::getContainer()->get('doctrine')->getManager();
        $em->getConnection()->executeStatement('UPDATE register_ticket SET business_date = CURRENT_DATE - 1 WHERE id = ?', [$mine['id']]);
        $this->api('POST', '/api/till/tickets/'.$mine['id'].'/payment', ['payment' => 'cash']);
        self::assertResponseStatusCodeSame(422);
        $this->loginAs($owner);
        self::assertSame('cash', $this->api('POST', '/api/till/tickets/'.$mine['id'].'/payment', ['payment' => 'cash'])['payment']);
    }

    public function testCreditCustomersD17AndRepayment(): void
    {
        $owner = $this->createCafe('Café Kredi');
        $this->loginAs($owner);
        $this->api('PUT', '/api/treasury/opening', ['cash' => 0, 'bank' => 0, 'startsOn' => (new \DateTimeImmutable('yesterday'))->format('Y-m-d')]);
        $this->api('PATCH', '/api/settings', ['salesMode' => 'register']);
        $articles = array_column($this->api('GET', '/api/articles'), 'id', 'name');
        $this->api('PATCH', '/api/articles/'.$articles['Expresso'], ['salePrice' => 1_500]);
        $sell = fn (string $payment, int $qty, array $more = []) => $this->api('POST', '/api/till/sell', ['lines' => [['articleId' => $articles['Expresso'], 'quantity' => $qty]], 'payment' => $payment] + $more);

        // À crédit sans nom : refusé
        $sell('credit', 2);
        self::assertResponseStatusCodeSame(422);
        $t = $sell('credit', 2, ['customer' => 'Hédi']);
        self::assertResponseStatusCodeSame(201);
        self::assertSame(['credit', 'Hédi'], [$t['payment'], $t['customer']]);
        $sell('credit', 4, ['customer' => 'hedi']);
        $sell('d17', 2);
        $sell('cash', 2);

        $till = $this->api('GET', '/api/till');
        self::assertSame(['count' => 4, 'total' => 15_000, 'cash' => 3_000, 'card' => 0, 'd17' => 3_000, 'credit' => 9_000], $till['totals']);

        // Qui doit combien : « Hédi » et « hedi » sont le même client
        $credits = $this->api('GET', '/api/till/credits');
        self::assertCount(1, $credits['customers']);
        self::assertSame(9_000, $credits['total']);
        $id = $credits['customers'][0]['id'];

        // Un ticket à crédit ne change pas de paiement : il se règle avec « il a payé »
        $this->api('POST', '/api/till/tickets/'.$t['id'].'/payment', ['payment' => 'cash']);
        self::assertResponseStatusCodeSame(422);
        $this->api('POST', '/api/till/credits/'.$id.'/payment', ['amount' => 10_000, 'payment' => 'cash']);
        self::assertResponseStatusCodeSame(422, 'Plus que ce qu\'il doit : refusé.');
        $after = $this->api('POST', '/api/till/credits/'.$id.'/payment', ['amount' => 6_000, 'payment' => 'cash']);
        self::assertResponseStatusCodeSame(201);
        self::assertSame(3_000, $after['owed']);
        self::assertCount(3, $after['history']);

        // La caisse attend les espèces des ventes et du remboursement ; la trésorerie compte chacun une fois
        $closure = array_values(array_filter($this->api('GET', '/api/closures'), static fn ($c) => 'Caisse' === $c['register']))[0];
        self::assertSame(3_000 + 6_000, $closure['expectedCash']);
        self::assertSame(9_000, $closure['creditAmount']);
        $treasury = $this->api('GET', '/api/treasury');
        self::assertSame(3_000 + 6_000, $treasury['balances']['cash']);
        self::assertSame(3_000, $treasury['balances']['bank']);

        // Plafond de crédit
        $this->api('PATCH', '/api/till/credits/'.$id, ['creditLimit' => 5_000]);
        $sell('credit', 2, ['customer' => 'Hédi']);
        self::assertResponseStatusCodeSame(422);

        // Comptabilité : le crédit va au compte client 411, soldé par le remboursement
        $month = (new \DateTimeImmutable('today'))->format('Y-m');
        $balance = array_column($this->api('GET', '/api/accounting/ledger?from='.$month.'&to='.$month)['balance'], 'balance', 'account');
        self::assertSame(3_000, $balance['411']);
    }

    public function testOfflineResendMakesOneTicketAndChosenEmployeesOnly(): void
    {
        $owner = $this->createCafe('Café Réseau');
        $this->loginAs($owner);
        $this->api('PATCH', '/api/settings', ['salesMode' => 'register']);
        $articles = array_column($this->api('GET', '/api/articles'), 'id', 'name');
        $this->api('PATCH', '/api/articles/'.$articles['Expresso'], ['salePrice' => 1_500]);
        $sale = ['lines' => [['articleId' => $articles['Expresso'], 'quantity' => 1]], 'payment' => 'cash', 'clientRef' => 'tel-1-0001'];
        $a = $this->api('POST', '/api/till/sell', $sale);
        $b = $this->api('POST', '/api/till/sell', $sale);
        self::assertSame($a['id'], $b['id'], 'La même vente renvoyée ne fait qu\'un ticket.');
        self::assertSame(1, $this->api('GET', '/api/till')['totals']['count']);

        // Le propriétaire ouvre la caisse à certains employés seulement
        $sami = $this->api('POST', '/api/accounts', ['email' => 'sami.reseau@example.test', 'name' => 'Sami', 'role' => 'employee']);
        $this->api('PATCH', '/api/settings', ['tillAccountIds' => []]);
        self::assertSame([], $this->api('GET', '/api/me')['tillAccountIds']);
        $this->logout();
        $this->useToken($this->api('POST', '/api/login', ['email' => 'sami.reseau@example.test', 'password' => $sami['temporaryPassword']])['token']);
        $this->api('PATCH', '/api/me', ['currentPassword' => $sami['temporaryPassword'], 'newPassword' => $sami['temporaryPassword'].'-perso']);
        self::assertFalse($this->api('GET', '/api/me')['canUseTill']);
        $this->api('POST', '/api/till/sell', ['lines' => [['articleId' => $articles['Expresso'], 'quantity' => 1]], 'payment' => 'cash']);
        self::assertResponseStatusCodeSame(422);
        $this->loginAs($owner);
        $this->api('PATCH', '/api/settings', ['tillAccountIds' => null]);
        self::assertNull($this->api('GET', '/api/me')['tillAccountIds']);
    }

    public function testDayEndHourFloatAndDrawerOuts(): void
    {
        $owner = $this->createCafe('Café de Nuit');
        $this->loginAs($owner);
        $this->api('PUT', '/api/treasury/opening', ['cash' => 0, 'bank' => 0, 'startsOn' => (new \DateTimeImmutable('yesterday'))->format('Y-m-d')]);
        $this->api('PATCH', '/api/settings', ['salesMode' => 'register', 'dayEndsAt' => 4, 'cashFloat' => 50_000]);
        $me = $this->api('GET', '/api/me');
        self::assertSame([4, 50_000], [$me['dayEndsAt'], $me['cashFloat']]);
        $this->api('PATCH', '/api/settings', ['dayEndsAt' => 9]);
        self::assertResponseStatusCodeSame(422);

        $cafe = static::getContainer()->get('doctrine')->getManager()->getRepository(\App\Entity\Cafe::class)->findOneBy(['name' => 'Café de Nuit']);
        self::assertSame('2026-12-23', $cafe->businessDay(new \DateTimeImmutable('2026-12-24 02:30'))->format('Y-m-d'), 'À 2 h 30, la vente compte pour la veille.');
        self::assertSame('2026-12-24', $cafe->businessDay(new \DateTimeImmutable('2026-12-24 04:00'))->format('Y-m-d'));

        $articles = array_column($this->api('GET', '/api/articles'), 'id', 'name');
        $this->api('PATCH', '/api/articles/'.$articles['Expresso'], ['salePrice' => 1_500]);
        $this->api('POST', '/api/till/sell', ['lines' => [['articleId' => $articles['Expresso'], 'quantity' => 20]], 'payment' => 'cash']);
        $closure = array_values(array_filter($this->api('GET', '/api/closures'), static fn ($c) => 'Caisse' === $c['register']))[0];
        // Tiroir : 50 DT de fond + 30 DT de ventes − 8 DT de lait acheté = 72 DT comptés
        $counted = $this->api('POST', '/api/closures/'.$closure['id'].'/cash-count', ['countedCash' => 72_000, 'openingFloat' => 50_000, 'outs' => [['label' => 'Lait', 'amount' => 8_000]]]);
        self::assertResponseIsSuccessful();
        self::assertSame([0, 50_000, 8_000], [$counted['cashGap'], $counted['openingFloat'], $counted['drawerOuts']]);
        $expenses = $this->api('GET', '/api/expenses');
        self::assertContains('Lait (sortie de caisse)', array_column($expenses['expenses'] ?? $expenses, 'label'));
        // Trésorerie : 30 DT de ventes − 8 DT de lait (le fond de caisse n'est pas une recette)
        self::assertSame(22_000, $this->api('GET', '/api/treasury')['balances']['cash']);
    }

    public function testFinishMyDayListsTheEveningSteps(): void
    {
        $owner = $this->createCafe('Café du Soir');
        $this->loginAs($owner);
        $this->api('PATCH', '/api/settings', ['salesMode' => 'register']);
        $steps = array_column($this->api('GET', '/api/day/finish')['steps'], null, 'key');
        self::assertSame(['till', 'cash', 'summary'], array_keys(array_diff_key($steps, ['handover' => 1])));
        self::assertFalse($steps['till']['done']);
        self::assertNull($steps['cash']['closureId']);

        $articles = array_column($this->api('GET', '/api/articles'), 'id', 'name');
        $this->api('PATCH', '/api/articles/'.$articles['Expresso'], ['salePrice' => 1_500]);
        $this->api('POST', '/api/till/sell', ['lines' => [['articleId' => $articles['Expresso'], 'quantity' => 2]], 'payment' => 'cash']);
        $finish = $this->api('GET', '/api/day/finish');
        $steps = array_column($finish['steps'], null, 'key');
        self::assertTrue($steps['till']['done']);
        self::assertFalse($steps['cash']['done']);
        self::assertSame(3_000, $finish['summary']['revenue']);
        $this->api('POST', '/api/closures/'.$steps['cash']['closureId'].'/cash-count', ['countedCash' => 3_000]);
        $steps = array_column($this->api('GET', '/api/day/finish')['steps'], null, 'key');
        self::assertSame([true, 'Caisse juste.'], [$steps['cash']['done'], $steps['cash']['detail']]);
    }

    public function testGettingStartedPointsAtStarterArticlesAtZero(): void
    {
        $owner = $this->createCafe('Café Neuf');
        $this->loginAs($owner);
        $steps = array_column($this->api('GET', '/api/getting-started')['steps'], null, 'key');
        self::assertFalse($steps['salesMode']['done']);
        self::assertFalse($steps['prices']['done'], 'Les articles de départ sont à 0 DT.');
        self::assertStringContainsString('à 0 DT', $steps['prices']['detail']);
        $this->api('PATCH', '/api/settings', ['salesMode' => 'register']);
        foreach ($this->api('GET', '/api/articles') as $a) {
            $this->api('PATCH', '/api/articles/'.$a['id'], ['salePrice' => 2_000]);
        }
        $steps = array_column($this->api('GET', '/api/getting-started')['steps'], null, 'key');
        self::assertTrue($steps['prices']['done']);
        self::assertTrue($steps['salesMode']['done']);
    }

    /** Encaissé, puis passé au bar ou en cuisine : il rejoint les commandes des tables, sans vente ni stock en plus. */
    public function testTicketGoesToThePreparationScreen(): void
    {
        $owner = $this->createCafe('Café du Port');
        $this->loginAs($owner);
        $articles = array_column($this->api('GET', '/api/articles'), 'id', 'name');
        $this->api('PATCH', '/api/articles/'.$articles['Expresso'], ['salePrice' => 1_500, 'station' => 'bar']);
        $this->api('PATCH', '/api/articles/'.$articles['Cappuccino'], ['salePrice' => 3_000, 'station' => 'kitchen']);
        self::assertSame('bar', self::byName($this->api('GET', '/api/till')['articles'], 'Expresso')['station']);
        $sell = fn (array $lines) => $this->api('POST', '/api/till/sell', ['lines' => $lines, 'payment' => 'cash']);
        $ticket = $sell([['articleId' => $articles['Expresso'], 'quantity' => 2], ['articleId' => $articles['Cappuccino'], 'quantity' => 1]]);
        self::assertFalse($ticket['sent']);
        self::assertSame([], $this->api('GET', '/api/orders/kitchen?till=1'));

        $url = '/api/till/tickets/'.$ticket['id'];
        self::assertTrue($this->api('POST', $url.'/prepare')['sent']);
        // Un second appui ne l'envoie pas deux fois ; une application pas à jour ne le voit pas
        $this->api('POST', $url.'/prepare');
        self::assertCount(1, $list = $this->api('GET', '/api/orders/kitchen?till=1'));
        self::assertSame([], $this->api('GET', '/api/orders/kitchen'));
        self::assertSame([true, 'Caisse', ['Expresso', 'Cappuccino']], [$list[0]['till'], $list[0]['table'], array_column($list[0]['lines'], 'label')]);
        self::assertSame(6_000, $this->api('GET', '/api/till')['totals']['total']);
        $this->rawGet($url.'/kitchen-ticket?station=bar');
        self::assertResponseIsSuccessful();
        self::assertStringContainsString('Expresso', (string) $this->client->getResponse()->getContent());
        self::assertStringNotContainsString('Cappuccino', (string) $this->client->getResponse()->getContent());

        // Le bar a fini, la cuisine pas encore ; un appui par erreur se défait
        $this->api('POST', $url.'/ready', ['station' => 'bar']);
        self::assertSame([], $this->api('GET', '/api/orders/kitchen?till=1&station=bar'));
        self::assertSame(['Cappuccino'], array_column($this->api('GET', '/api/orders/kitchen?till=1&station=kitchen')[0]['lines'], 'label'));
        $this->api('POST', $url.'/ready', ['line' => 0, 'ready' => false]);
        self::assertCount(1, $this->api('GET', '/api/orders/kitchen?till=1&station=bar'));
        $this->api('POST', $url.'/ready');
        self::assertSame([], $this->api('GET', '/api/orders/kitchen?till=1'));

        // Rien à préparer, ou ticket annulé : refusé
        $this->api('PATCH', '/api/articles/'.$articles['Expresso'], ['station' => 'none']);
        $this->api('POST', '/api/till/tickets/'.$sell([['articleId' => $articles['Expresso'], 'quantity' => 1]])['id'].'/prepare');
        self::assertResponseStatusCodeSame(422);
        $last = $sell([['articleId' => $articles['Cappuccino'], 'quantity' => 1]]);
        $this->api('POST', '/api/till/tickets/'.$last['id'].'/prepare');
        $this->api('POST', '/api/till/tickets/'.$last['id'].'/cancel', ['reason' => 'Erreur']);
        self::assertSame([], $this->api('GET', '/api/orders/kitchen?till=1'));
    }

    public function testBestSellersKeepTheirPlaceForAWeek(): void
    {
        $owner = $this->createCafe('Café du Port');
        $this->loginAs($owner);
        $articles = array_column($this->api('GET', '/api/articles'), 'id', 'name');
        foreach (['Expresso', 'Cappuccino'] as $name) {
            $this->api('PATCH', '/api/articles/'.$articles[$name], ['salePrice' => 1_500]);
        }
        $em = static::getContainer()->get(\Doctrine\ORM\EntityManagerInterface::class);
        $cafe = $em->find(\App\Entity\Cafe::class, $owner->getCafe()->getId());
        $monday = $cafe->businessDay()->setTime(0, 0)->modify('monday this week');
        // La semaine en cours et les ventes trop anciennes ne changent pas la rangée
        foreach ([['-1 day', 'Cappuccino', 9], ['-28 days', 'Expresso', 5], ['-29 days', 'Expresso', 90], ['+0 day', 'Expresso', 90]] as [$when, $name, $quantity]) {
            $closure = new \App\Entity\CashClosure($cafe, 'Caisse');
            $closure->setBusinessDate($monday->modify($when));
            $closure->setAmounts($quantity * 1_500, $quantity * 1_500, 0);
            $line = new \App\Entity\SaleLine($name, $quantity, $quantity * 1_500);
            $line->setArticle($em->find(\App\Entity\Article::class, $articles[$name]));
            $closure->addLine($line);
            $closure->setStatus(\App\Enum\DocumentStatus::Validated);
            $em->persist($closure);
        }
        $em->flush();
        foreach ([$this->api('GET', '/api/till')['articles'], $this->api('GET', '/api/orders/articles')] as $list) {
            self::assertSame([1, 2], [self::byName($list, 'Cappuccino')['top'], self::byName($list, 'Expresso')['top']]);
        }
    }

    public function testTodaysGoalFollowsTheSales(): void
    {
        $this->loginAs($this->createCafe('Café du Port'));
        $articles = array_column($this->api('GET', '/api/articles'), 'id', 'name');
        $this->api('PATCH', '/api/articles/'.$articles['Expresso'], ['salePrice' => 1_500]);
        $this->api('PATCH', '/api/articles/'.$articles['Cappuccino'], ['salePrice' => 3_000]);
        self::assertNull(self::byName($this->api('GET', '/api/till')['articles'], 'Expresso')['goal']);
        $this->api('PUT', '/api/team-goals', ['period' => 'day', 'items' => [['name' => 'Expresso', 'target' => 25]]]);
        self::assertResponseIsSuccessful();
        $this->api('POST', '/api/till/sell', ['lines' => [['articleId' => $articles['Expresso'], 'quantity' => 3]], 'payment' => 'cash']);
        foreach ([$this->api('GET', '/api/till')['articles'], $this->api('GET', '/api/orders/articles')] as $list) {
            self::assertSame(['place' => 1, 'target' => 25, 'sold' => 3], self::byName($list, 'Expresso')['goal']);
            self::assertNull(self::byName($list, 'Cappuccino')['goal']);
        }
    }
}
