<?php

namespace App\Tests\Functional;

use Doctrine\ORM\EntityManagerInterface;

/**
 * Commande de salle : options par plat, cuisine et bar, changement de table, plat retiré.
 */
final class RoomServiceTest extends ApiTestCase
{
    private array $articles;
    private array $tables;
    private \App\Entity\User $owner;

    protected function setUp(): void
    {
        parent::setUp();
        $this->owner = $this->createCafe('Chez Options');
        $this->loginAs($this->owner);
        $this->articles = array_column($this->api('GET', '/api/articles'), 'id', 'name');
        $this->api('PATCH', '/api/articles/'.$this->articles['Expresso'], ['salePrice' => 1_500, 'options' => [
            ['name' => 'Sucre', 'required' => true, 'choices' => [['name' => 'Sans sucre'], ['name' => 'Normal']]],
            ['name' => 'Suppléments', 'multiple' => true, 'choices' => [['name' => 'Lait', 'price' => 500], ['name' => 'Chantilly', 'price' => 1_000]]],
        ]]);
        self::assertResponseIsSuccessful();
        $steak = $this->api('POST', '/api/articles', ['name' => 'Steak', 'category' => 'Plats', 'salePrice' => 25_000]);
        self::assertSame([null, 'kitchen'], [$steak['station'], $steak['defaultStation']]);
        $this->articles['Steak'] = $steak['id'];
        $this->tables = $this->api('PUT', '/api/tables', ['count' => 3])['tables'];
    }

    public function testAShortNameReachesTheTillAndTheOrders(): void
    {
        $id = $this->articles['Steak'];
        self::assertSame('Steak court', $this->api('PATCH', '/api/articles/'.$id, ['shortName' => ' Steak court '])['shortName']);
        $shortNames = array_column($this->api('GET', '/api/orders/articles'), 'shortName', 'name');
        self::assertSame('Steak court', $shortNames['Steak']);
        self::assertNull($shortNames['Expresso']);
        self::assertSame('Steak court', array_column($this->api('GET', '/api/till')['articles'], 'shortName', 'name')['Steak']);
        $this->api('PATCH', '/api/articles/'.$id, ['shortName' => str_repeat('a', 25)]);
        self::assertResponseStatusCodeSame(422);
        self::assertNull($this->api('PATCH', '/api/articles/'.$id, ['shortName' => ''])['shortName']);
    }

    private function take(int $table, array $lines): array
    {
        return $this->api('POST', '/api/orders', ['tableId' => $this->tables[$table]['id'], 'lines' => $lines]);
    }

    private static function sugar(string $choice, string ...$extras): array
    {
        return [['group' => 'Sucre', 'choice' => $choice], ...array_map(static fn ($e) => ['group' => 'Suppléments', 'choice' => $e], $extras)];
    }

    /** Le caissier de service, sans droit de gérant */
    private function employee(): void
    {
        $email = sprintf('serveur-%s@example.test', bin2hex(random_bytes(4)));
        $password = $this->api('POST', '/api/accounts', ['email' => $email, 'name' => 'Nour', 'role' => 'employee'])['temporaryPassword'];
        $this->logout();
        $this->useToken($this->api('POST', '/api/login', ['email' => $email, 'password' => $password])['token']);
        $this->api('PATCH', '/api/me', ['currentPassword' => $password, 'newPassword' => $password.'-perso']);
        self::assertResponseIsSuccessful();
    }

    public function testOptionsAreCheckedPricedAndPrinted(): void
    {
        $coffee = $this->articles['Expresso'];
        // Choix obligatoire oublié, choix inconnu, deux choix là où un seul est permis
        foreach ([[], self::sugar('Miel'), [...self::sugar('Normal'), ...self::sugar('Sans sucre')], [...self::sugar('Normal'), ['group' => 'Taille', 'choice' => 'Grand']]] as $bad) {
            $this->take(0, [['articleId' => $coffee, 'quantity' => 1, 'options' => $bad]]);
            self::assertResponseStatusCodeSame(422);
        }
        // Le même café avec deux réglages ; le prix envoyé par l'appareil est ignoré
        $order = $this->take(0, [
            ['articleId' => $coffee, 'quantity' => 2, 'options' => [['group' => 'Sucre', 'choice' => 'Sans sucre', 'price' => -500], ['group' => 'Suppléments', 'choice' => 'Lait']]],
            ['articleId' => $coffee, 'quantity' => 1, 'options' => self::sugar('Normal'), 'note' => 'bien serré'],
        ]);
        self::assertResponseStatusCodeSame(201);
        self::assertSame([2_000, 1_500], array_column($order['lines'], 'unitPrice'));
        self::assertSame(['Sans sucre, Lait', 'Normal · bien serré'], array_column($order['lines'], 'detail'));
        self::assertSame(5_500, $order['total']);

        // Exactement la même ligne deux fois : refusée
        $this->take(0, [['articleId' => $coffee, 'quantity' => 1, 'options' => self::sugar('Normal')], ['articleId' => $coffee, 'quantity' => 1, 'options' => self::sugar('Normal')]]);
        self::assertResponseStatusCodeSame(422);

        $this->rawGet('/api/orders/'.$order['id'].'/ticket');
        self::assertStringContainsString('Sans sucre, Lait', (string) $this->client->getResponse()->getContent());
        // La vente du jour compte 3 expressos et les suppléments
        $sale = $this->api('GET', '/api/closures')[0];
        self::assertSame(5_500, $sale['totalCollected']);
    }

    public function testKitchenAndBarEachSeeTheirDishesUntilReady(): void
    {
        $order = $this->take(0, [['articleId' => $this->articles['Expresso'], 'quantity' => 1, 'options' => self::sugar('Normal')], ['articleId' => $this->articles['Steak'], 'quantity' => 2, 'note' => 'saignant']]);
        $this->employee();
        $kitchen = $this->api('GET', '/api/orders/kitchen?station=kitchen');
        self::assertCount(1, $kitchen);
        self::assertSame([['Steak', 2, 'saignant']], array_map(static fn ($l) => [$l['label'], $l['quantity'], $l['detail']], $kitchen[0]['lines']));
        self::assertSame(['Expresso'], array_column($this->api('GET', '/api/orders/kitchen?station=bar')[0]['lines'], 'label'));

        // Bon de cuisine : sans prix
        $this->rawGet('/api/orders/'.$order['id'].'/kitchen-ticket?station=kitchen');
        $html = (string) $this->client->getResponse()->getContent();
        self::assertStringContainsString('2 × Steak', $html);
        self::assertStringNotContainsString('Expresso', $html);
        self::assertStringNotContainsString('25,000', $html);

        $ready = $this->api('POST', '/api/orders/'.$order['id'].'/ready', ['station' => 'kitchen']);
        self::assertSame([false, true], array_column($ready['lines'], 'ready'));
        self::assertSame([], $this->api('GET', '/api/orders/kitchen?station=kitchen'));
        self::assertCount(1, $this->api('GET', '/api/orders/kitchen'));
        // Appui par erreur : le plat revient
        $this->api('POST', '/api/orders/'.$order['id'].'/ready', ['station' => 'kitchen', 'ready' => false]);
        self::assertCount(1, $this->api('GET', '/api/orders/kitchen?station=kitchen'));
    }

    public function testMovingTableTakesTheBillAlong(): void
    {
        $this->take(0, [['articleId' => $this->articles['Steak'], 'quantity' => 1]]);
        $this->take(1, [['articleId' => $this->articles['Steak'], 'quantity' => 2]]);
        $this->employee();
        $this->api('POST', '/api/tables/'.$this->tables[2]['id'].'/move', ['toTableId' => $this->tables[0]['id']]);
        self::assertResponseStatusCodeSame(422);
        $bill = $this->api('POST', '/api/tables/'.$this->tables[0]['id'].'/move', ['toTableId' => $this->tables[1]['id']]);
        self::assertResponseIsSuccessful();
        self::assertSame(75_000, $bill['total']);
        self::assertStringContainsString('Table 1 → Table 2', implode(' ', array_merge(...array_column($bill['orders'], 'adjustments'))));
        self::assertSame([], $this->api('GET', '/api/tables/'.$this->tables[0]['id'].'/bill')['lines']);
    }

    public function testMovingToAnotherEstablishmentIsRefused(): void
    {
        $this->take(0, [['articleId' => $this->articles['Steak'], 'quantity' => 1]]);
        $mine = $this->tables[0]['id'];
        $this->loginAs($other = $this->createCafe('Autre café'));
        $theirs = $this->api('PUT', '/api/tables', ['count' => 1])['tables'][0]['id'];
        $this->api('POST', "/api/tables/$mine/move", ['toTableId' => $theirs]);
        self::assertResponseStatusCodeSame(404);
        $this->loginAs($this->owner);
        $this->api('POST', "/api/tables/$mine/move", ['toTableId' => $theirs]);
        self::assertResponseStatusCodeSame(404);
    }

    public function testOneDishIsRemovedWithItsReason(): void
    {
        $order = $this->take(0, [['articleId' => $this->articles['Steak'], 'quantity' => 2], ['articleId' => $this->articles['Expresso'], 'quantity' => 1, 'options' => self::sugar('Normal')]]);
        [$steak, $coffee] = $order['lines'];
        $this->employee();
        $url = '/api/orders/'.$order['id'].'/lines/';
        $this->api('POST', $url.$steak['id'].'/remove', ['reason' => ' ']);
        self::assertResponseStatusCodeSame(422);
        $after = $this->api('POST', $url.$steak['id'].'/remove', ['quantity' => 1, 'reason' => 'Erreur de commande']);
        self::assertResponseIsSuccessful();
        self::assertSame(26_500, $after['total']);
        self::assertMatchesRegularExpression('/^1 × Steak retiré à \d\d:\d\d par Nour : Erreur de commande$/', $after['adjustments'][0]);

        // Commande partie depuis plus de 5 minutes : au gérant de décider
        static::getContainer()->get(EntityManagerInterface::class)->getConnection()->executeStatement("UPDATE table_order SET validated_at = validated_at - INTERVAL '10 minutes' WHERE id = ?", [$order['id']]);
        $this->api('POST', $url.$steak['id'].'/remove', ['reason' => 'Trop long']);
        self::assertResponseStatusCodeSame(422);
        $this->loginAs($this->owner);
        $after = $this->api('POST', $url.$steak['id'].'/remove', ['reason' => 'Trop long']);
        self::assertSame(1_500, $after['total']);
        self::assertSame(1_500, $this->api('GET', '/api/closures')[0]['totalCollected']);
        // Le dernier plat : on annule la commande
        $this->api('POST', $url.$coffee['id'].'/remove', ['reason' => 'Parti']);
        self::assertResponseStatusCodeSame(422);
        // Addition réglée : plus rien ne se retire
        $this->api('POST', '/api/tables/'.$this->tables[0]['id'].'/bill', ['payments' => [['method' => 'cash', 'amount' => 1_500]]]);
        $this->api('POST', $url.$coffee['id'].'/remove', ['reason' => 'Parti']);
        self::assertResponseStatusCodeSame(422);
    }

    public function testTillSellsWithOptions(): void
    {
        $this->api('PATCH', '/api/settings', ['salesMode' => 'register']);
        $ticket = $this->api('POST', '/api/till/sell', ['payment' => 'cash', 'lines' => [
            ['articleId' => $this->articles['Expresso'], 'quantity' => 1, 'options' => self::sugar('Sans sucre', 'Lait', 'Chantilly')],
            ['articleId' => $this->articles['Expresso'], 'quantity' => 2, 'options' => self::sugar('Normal')],
        ]]);
        self::assertResponseStatusCodeSame(201);
        self::assertSame(['Expresso · Sans sucre, Lait, Chantilly', 'Expresso · Normal'], array_column($ticket['lines'], 'label'));
        self::assertSame(6_000, $ticket['total']);
        self::assertSame(6_000, $this->api('GET', '/api/closures')[0]['totalCollected']);
    }
}
