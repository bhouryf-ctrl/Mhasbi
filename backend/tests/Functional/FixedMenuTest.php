<?php

namespace App\Tests\Functional;

/** Menu à prix fixe : une ligne pour le client, les articles choisis pour le stock, la préparation, les ventes et la TVA. */
final class FixedMenuTest extends ApiTestCase
{
    /** @var array<string, int> */
    private array $articles;

    /** @var list<array<string, mixed>> */
    private array $tables;

    private int $menu;

    private function setUpMenu(): void
    {
        $this->loginAs($this->createCafe('Café des Arts'));
        $this->api('PATCH', '/api/settings', ['salesMode' => 'room', 'stockHidesArticles' => true]);
        self::assertResponseIsSuccessful();
        $this->tables = $this->api('PUT', '/api/tables', ['count' => 2])['tables'];
        $raw = $this->api('POST', '/api/products', ['name' => 'Escalope crue', 'unit' => 'u']);
        $this->api('POST', '/api/inventory', ['counts' => [['productId' => $raw['id'], 'counted' => 3]]]);
        self::assertResponseIsSuccessful();
        foreach ([['Salade', 6_000, 7, 'kitchen', []], ['Escalope', 14_000, 7, 'kitchen', [['productId' => $raw['id'], 'quantity' => 1]]], ['Jus frais', 5_000, 19, 'bar', []]] as [$name, $price, $vat, $station, $recipe]) {
            $this->articles[$name] = $this->api('POST', '/api/articles', ['name' => $name, 'salePrice' => $price, 'vatRate' => $vat, 'station' => $station, 'recipe' => $recipe])['id'];
            self::assertResponseIsSuccessful();
        }
        $this->menu = $this->api('POST', '/api/articles', ['name' => 'Menu midi', 'salePrice' => 20_000, 'vatRate' => 7, 'options' => $this->courses()])['id'];
        self::assertResponseIsSuccessful();
    }

    private function courses(): array
    {
        $a = $this->articles;

        return [
            ['name' => 'Entrée', 'required' => true, 'multiple' => false, 'choices' => [['articleId' => $a['Salade'], 'price' => 0]]],
            ['name' => 'Plat', 'required' => true, 'multiple' => false, 'choices' => [['articleId' => $a['Escalope'], 'price' => 2_000]]],
            ['name' => 'Boisson', 'required' => false, 'multiple' => false, 'choices' => [['articleId' => $a['Jus frais'], 'price' => 0]]],
        ];
    }

    private function line(int $quantity = 1): array
    {
        return ['articleId' => $this->menu, 'quantity' => $quantity, 'options' => [['group' => 'Entrée', 'choice' => 'Salade'], ['group' => 'Plat', 'choice' => 'Escalope'], ['group' => 'Boisson', 'choice' => 'Jus frais']]];
    }

    private function stock(): int
    {
        return array_column($this->api('GET', '/api/products'), 'quantity', 'name')['Escalope crue'];
    }

    /** @return array<string, array{int, int}> */
    private function sold(string $register): array
    {
        $sale = array_values(array_filter($this->api('GET', '/api/closures'), static fn ($c) => $register === $c['register']))[0];
        $out = [];
        foreach ($this->api('GET', '/api/closures/'.$sale['id'])['lines'] as $l) {
            $out[$l['label']] = [$l['quantity'], $l['amount']];
        }
        ksort($out);

        return $out;
    }

    public function testAMenuAtTheTableReachesEachStationAndTheStock(): void
    {
        $this->setUpMenu();
        $order = $this->api('POST', '/api/orders', ['tableId' => $this->tables[0]['id'], 'lines' => [$this->line(2)]]);
        self::assertResponseStatusCodeSame(201);
        // 20 DT + 2 DT de supplément, deux fois
        self::assertSame([44_000, 1], [$order['total'], \count($order['lines'])]);
        self::assertSame(1, $this->stock());

        $kitchen = $this->api('GET', '/api/orders/kitchen?station=kitchen')[0]['lines'];
        $bar = $this->api('GET', '/api/orders/kitchen?station=bar')[0]['lines'];
        self::assertSame(['Salade, Escalope', 'Jus frais'], [$kitchen[0]['detail'], $bar[0]['detail']]);
        $all = $this->api('GET', '/api/orders/kitchen')[0]['lines'][0];
        self::assertSame([['kitchen', 'Salade, Escalope'], ['bar', 'Jus frais']], array_map(static fn ($p) => [$p['station'], $p['detail']], $all['places']));
        // La cuisine a fini : la ligne n'est prête qu'avec la boisson du bar
        self::assertSame([false], array_column($this->api('POST', '/api/orders/'.$order['id'].'/ready', ['station' => 'kitchen'])['lines'], 'ready'));
        self::assertSame([], $this->api('GET', '/api/orders/kitchen?station=kitchen'));
        self::assertCount(1, $this->api('GET', '/api/orders/kitchen?station=bar'));
        self::assertSame([true], array_column($this->api('POST', '/api/orders/'.$order['id'].'/ready', ['station' => 'bar'])['lines'], 'ready'));

        // 22 DT partagés selon la carte : 6, 14 et 5 sur 25
        self::assertSame(['Escalope' => [2, 24_640], 'Jus frais' => [2, 8_800], 'Salade' => [2, 10_560]], $this->sold('Commandes à table'));

        // Il reste une escalope : deux menus de plus sont refusés, un seul passe, puis le menu n'est plus proposé
        $this->api('POST', '/api/orders', ['tableId' => $this->tables[1]['id'], 'lines' => [$this->line(2)]]);
        self::assertResponseStatusCodeSame(422);
        $this->api('POST', '/api/orders', ['tableId' => $this->tables[1]['id'], 'lines' => [$this->line()]]);
        self::assertResponseStatusCodeSame(201);
        $states = array_column($this->api('GET', '/api/articles'), 'availability', 'id');
        self::assertTrue($states[$this->menu]['unavailable']);
        self::assertContains('Escalope', $states[$this->menu]['missing']);
    }

    public function testTheTillCountsEachArticleAndItsVat(): void
    {
        $this->setUpMenu();
        $ticket = $this->api('POST', '/api/till/sell', ['lines' => [$this->line()], 'payment' => 'cash']);
        self::assertResponseIsSuccessful();
        self::assertSame(22_000, $ticket['total']);
        self::assertSame(2, $this->stock());
        // Ticket : 17,600 DT à 7 % et 4,400 DT à 19 %
        $this->rawGet('/api/till/tickets/'.$ticket['id'].'/ticket');
        $html = (string) $this->client->getResponse()->getContent();
        self::assertStringContainsString('TVA 7', $html);
        self::assertStringContainsString('TVA 19', $html);
        self::assertSame(['Escalope' => [1, 12_320], 'Jus frais' => [1, 4_400], 'Salade' => [1, 5_280]], $this->sold('Caisse'));

        // Rayon vide pour la boisson : elle disparaît des choix, le menu reste
        $this->api('PUT', '/api/articles/'.$this->articles['Jus frais'].'/availability', ['state' => 'off']);
        self::assertResponseIsSuccessful();
        $shown = array_column($this->api('GET', '/api/till')['articles'], null, 'id')[$this->menu];
        self::assertSame(['Entrée', 'Plat'], array_column($shown['options'], 'name'));
    }

    public function testMenusFollowTheArticles(): void
    {
        $this->setUpMenu();
        $this->api('PATCH', '/api/articles/'.$this->articles['Salade'], ['name' => 'Salade tunisienne']);
        $menu = array_column($this->api('GET', '/api/articles'), null, 'id')[$this->menu];
        self::assertSame('Salade tunisienne', $menu['options'][0]['choices'][0]['name']);

        // Ni menu dans un menu, ni article d'un menu qui devient un menu, ni article inconnu
        foreach ([[$this->articles['Jus frais'], [['name' => 'Avec', 'choices' => [['articleId' => $this->articles['Salade']]]]]],
            [$this->articles['Jus frais'], [['name' => 'Avec', 'choices' => [['articleId' => $this->menu]]]]],
            [$this->menu, [['name' => 'Plat', 'choices' => [['articleId' => 999_999]]]]]] as [$id, $options]) {
            $this->api('PATCH', '/api/articles/'.$id, ['options' => $options]);
            self::assertResponseStatusCodeSame(422);
        }
    }
}
