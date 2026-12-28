<?php

namespace App\Tests\Functional;

/** Articles indisponibles : grisés à la main ou par le stock, partout où ils se commandent. */
final class AvailabilityTest extends ApiTestCase
{
    /** @var array<string, int> */
    private array $articles;

    /** @var array<string, int> */
    private array $products;

    /** Chemin public de la table 1 et de la carte en ligne */
    private string $table;
    private string $menu;
    private \App\Entity\User $owner;

    protected function setUp(): void
    {
        parent::setUp();
        $this->owner = $this->createCafe('Café des Arts');
        $this->loginAs($this->owner);
        $this->articles = array_column($this->api('GET', '/api/articles'), 'id', 'name');
        $this->products = array_column($this->api('GET', '/api/products'), 'id', 'name');
        $this->api('PATCH', '/api/articles/'.$this->articles['Expresso'], ['salePrice' => 1_500]);
        $this->api('PATCH', '/api/articles/'.$this->articles['Cappuccino'], ['salePrice' => 3_000]);
        $this->table = parse_url($this->api('PUT', '/api/tables', ['count' => 2])['tables'][0]['url'], \PHP_URL_PATH);
        $this->menu = parse_url($this->api('GET', '/api/me')['menuUrl'], \PHP_URL_PATH);
    }

    private function state(string $article): array
    {
        return self::byName($this->api('GET', '/api/articles'), $article)['availability'];
    }

    private function set(string $article, string $state): array
    {
        $r = $this->api('PUT', '/api/articles/'.$this->articles[$article].'/availability', ['state' => $state]);
        self::assertResponseIsSuccessful();

        return $r['availability'];
    }

    private function recount(string $product, int $quantity): void
    {
        $this->api('POST', '/api/inventory', ['counts' => [['productId' => $this->products[$product], 'counted' => $quantity]]]);
        self::assertResponseIsSuccessful();
    }

    private function auto(bool $on = true): void
    {
        self::assertSame($on, $this->api('PATCH', '/api/settings', ['stockHidesArticles' => $on])['stockHidesArticles']);
    }

    /** Commande du client ; renvoie la réponse, puis reprend la session du propriétaire */
    private function order(string $article, int $quantity): array
    {
        $html = $this->html($this->table);
        preg_match('/const session = "([^"]+)"/', $html, $m);
        $this->client->request('POST', $this->table.'/orders', server: ['CONTENT_TYPE' => 'application/json'],
            content: json_encode(['lines' => [['articleId' => $this->articles[$article], 'quantity' => $quantity]], 'session' => $m[1]]));

        return $this->decode();
    }

    private function html(string $path): string
    {
        $this->client->request('GET', $path);
        self::assertResponseIsSuccessful();

        return (string) $this->client->getResponse()->getContent();
    }

    /** @return list<string> articles grisés sur une page du client */
    private function greyed(string $path): array
    {
        $this->html($path);

        return $this->client->getCrawler()->filter('li.gone .name')->each(static fn ($n) => trim($n->text()));
    }

    public function testManagerGreysADishEverywhere(): void
    {
        self::assertSame([], $this->greyed($this->menu));
        self::assertSame(['unavailable' => true, 'by' => 'manual', 'today' => false, 'missing' => [], 'kept' => false], $this->set('Cappuccino', 'off'));

        self::assertSame(['Cappuccino'], $this->greyed($this->menu));
        self::assertSame(['Cappuccino'], $this->greyed($this->table));
        self::assertStringContainsString('Indisponible', $this->html($this->menu));
        self::assertStringContainsString('غير متوفّر', $this->html($this->menu.'?lang=ar'));
        // Plus de bouton « Ajouter » sur cet article
        $this->html($this->table);
        self::assertCount(0, $this->client->getCrawler()->filter('li.gone .plus'));

        // Le client qui avait déjà la carte ouverte, et le serveur
        self::assertSame(['« Cappuccino » n\'est plus disponible : retirez-le de la commande.'], $this->order('Cappuccino', 1)['errors']);
        $tableId = $this->api('GET', '/api/tables')['tables'][0]['id'];
        $this->api('POST', '/api/orders', ['tableId' => $tableId, 'lines' => [['articleId' => $this->articles['Cappuccino'], 'quantity' => 1]]]);
        self::assertResponseStatusCodeSame(422);
        self::assertTrue(self::byName($this->api('GET', '/api/orders/articles'), 'Cappuccino')['unavailable']);

        // La caisse le grise, mais laisse vendre ce que le client a déjà en main
        self::assertTrue(self::byName($this->api('GET', '/api/till')['articles'], 'Cappuccino')['unavailable']);
        $this->api('POST', '/api/till/sell', ['lines' => [['articleId' => $this->articles['Cappuccino'], 'quantity' => 1]], 'payment' => 'cash']);
        self::assertResponseStatusCodeSame(201);

        self::assertFalse($this->set('Cappuccino', 'available')['unavailable']);
        self::assertSame([], $this->greyed($this->menu));
        $this->order('Cappuccino', 1);
        self::assertResponseStatusCodeSame(201);
    }

    public function testDishGreyedForTodayComesBackTomorrow(): void
    {
        self::assertTrue($this->set('Expresso', 'today')['today']);
        self::assertSame(['Expresso'], $this->greyed($this->menu));
        static::getContainer()->get('doctrine')->getConnection()->executeStatement("UPDATE article SET sold_out_on = sold_out_on - 1 WHERE sold_out");
        static::getContainer()->get('doctrine')->getManager()->clear();
        self::assertSame([], $this->greyed($this->menu));
        self::assertFalse($this->state('Expresso')['unavailable']);
    }

    public function testOneMissingIngredientGreysTheDishAndDeliveryBringsItBack(): void
    {
        $this->recount('Café en grain', 1000);
        $this->recount('Lait', 100); // un cappuccino en prend 120
        // Réglage éteint : le manque est signalé, rien n'est grisé
        self::assertSame([false, ['Lait']], [$this->state('Cappuccino')['unavailable'], $this->state('Cappuccino')['missing']]);
        self::assertSame([], $this->greyed($this->menu));

        $this->auto();
        self::assertSame([true, 'stock'], [$this->state('Cappuccino')['unavailable'], $this->state('Cappuccino')['by']]);
        // Tous les articles au lait, et seulement eux
        self::assertSame(['Cappuccino', 'Café latte', 'Chocolat chaud'], $this->greyed($this->menu));
        self::assertFalse($this->state('Expresso')['unavailable']);

        $this->recount('Lait', 1000);
        self::assertSame([], $this->greyed($this->menu));
    }

    public function testUntrackedOrNegativeStockNeverGreys(): void
    {
        $this->auto();
        // Rien n'a jamais été compté ni acheté : tout le stock est à zéro, rien ne se grise
        self::assertSame([], $this->greyed($this->menu));

        // Facture oubliée : la caisse vend plus que le stock connu
        $this->recount('Café en grain', 14);
        $this->api('POST', '/api/till/sell', ['lines' => [['articleId' => $this->articles['Expresso'], 'quantity' => 3]], 'payment' => 'cash']);
        self::assertResponseStatusCodeSame(201);
        self::assertFalse($this->state('Expresso')['unavailable']);
        $this->order('Expresso', 1);
        self::assertResponseStatusCodeSame(201);
    }

    public function testManagerOverrulesTheStockUntilTheNextCount(): void
    {
        $this->recount('Café en grain', 14);
        $this->recount('Café en grain', 0);
        $this->auto();
        self::assertTrue($this->state('Expresso')['unavailable']);
        $state = $this->set('Expresso', 'available');
        self::assertSame([false, true], [$state['unavailable'], $state['kept']]);
        $this->order('Expresso', 2);
        self::assertResponseStatusCodeSame(201);

        // Stock recompté : il décide de nouveau
        $this->recount('Café en grain', 14);
        self::assertFalse($this->state('Expresso')['unavailable']);
        $this->recount('Café en grain', 0);
        self::assertTrue($this->state('Expresso')['unavailable']);
    }

    public function testPuttingADishBackDoesNotHideALaterShortage(): void
    {
        $this->recount('Café en grain', 14);
        $this->auto();
        $this->set('Expresso', 'off');
        $this->set('Expresso', 'available'); // le stock était bon : rien à ignorer
        $this->api('POST', '/api/till/sell', ['lines' => [['articleId' => $this->articles['Expresso'], 'quantity' => 1]], 'payment' => 'cash']);
        self::assertSame('stock', $this->state('Expresso')['by']);
    }

    public function testOrderCannotTakeMoreThanTheStock(): void
    {
        $this->recount('Café en grain', 30); // deux expressos
        $this->auto();
        self::assertSame(['« Expresso » : il en reste 2. Baissez la quantité.'], $this->order('Expresso', 3)['errors']);
        $this->order('Expresso', 2);
        self::assertResponseStatusCodeSame(201);
    }

    public function testPendingOrderOnADishThatRunsOutIsFlaggedNotLost(): void
    {
        $this->recount('Café en grain', 14);
        $this->auto();
        $this->order('Expresso', 1);
        $this->order('Expresso', 1);
        self::assertResponseStatusCodeSame(201);
        [$second, $first] = $this->api('GET', '/api/orders?status=pending');
        self::assertFalse($first['lines'][0]['unavailable']);

        $this->api('POST', '/api/orders/'.$first['id'].'/validate');
        self::assertResponseIsSuccessful();
        $rows = array_column($this->api('GET', '/api/orders?status=today'), null, 'id');
        // Celle déjà acceptée continue ; l'autre attend la décision de l'équipe
        self::assertFalse($rows[$first['id']]['lines'][0]['unavailable']);
        self::assertTrue($rows[$second['id']]['lines'][0]['unavailable']);
        self::assertSame('pending', $rows[$second['id']]['status']);
    }

    public function testOnlyTheManagerChoosesAndOnlyInHisPlace(): void
    {
        $id = $this->articles['Expresso'];
        $this->api('PUT', "/api/articles/$id/availability", ['state' => 'peut-être']);
        self::assertResponseStatusCodeSame(422);
        $this->loginAs($this->createCafe('Autre café'));
        $this->api('PUT', "/api/articles/$id/availability", ['state' => 'off']);
        self::assertResponseStatusCodeSame(404);
    }
}
