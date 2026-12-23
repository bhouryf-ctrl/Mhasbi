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
        self::assertSame(['count' => true, 'tables' => true, 'register' => true], $settings['salesModes']);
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

        $till = $this->api('GET', '/api/till');
        self::assertSame(['count' => 2, 'total' => 10_500, 'cash' => 7_500, 'card' => 3_000], $till['totals']);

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
        self::assertSame(['count' => 1, 'total' => 3_000, 'cash' => 0, 'card' => 3_000], $this->api('GET', '/api/till')['totals']);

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
}
