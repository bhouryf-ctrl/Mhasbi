<?php

namespace App\Tests\Functional;

/** Prix selon l'heure : à table, au QR code et à la caisse. */
final class PriceRulesTest extends ApiTestCase
{
    /** @var array<string, int> */
    private array $articles;

    private function setUpCafe(): array
    {
        $this->loginAs($this->createCafe('Café des Arts'));
        $this->articles = array_column($this->api('GET', '/api/articles'), 'id', 'name');
        $this->api('PATCH', '/api/articles/'.$this->articles['Cappuccino'], ['salePrice' => 3_000]);
        $this->api('PATCH', '/api/articles/'.$this->articles['Expresso'], ['salePrice' => 1_500]);
        $this->api('PATCH', '/api/settings', ['salesMode' => 'room']);

        return $this->api('PUT', '/api/tables', ['count' => 1])['tables'][0];
    }

    /** Règle en cours toute la journée, quel que soit l'instant du test */
    private function rule(array $more = []): array
    {
        return $more + ['name' => 'Happy hour', 'days' => [1, 2, 3, 4, 5, 6, 7], 'from' => '12:00', 'to' => '11:59', 'percent' => -20, 'categories' => [], 'articles' => [$this->articles['Cappuccino']]];
    }

    public function testTheLowerPriceAppliesEverywhere(): void
    {
        $table = $this->setUpCafe();
        $saved = $this->api('PUT', '/api/price-rules', ['rules' => [$this->rule()]]);
        self::assertResponseIsSuccessful();
        self::assertSame('Happy hour', $saved['rules'][0]['name']);

        $lines = [['articleId' => $this->articles['Cappuccino'], 'quantity' => 2], ['articleId' => $this->articles['Expresso'], 'quantity' => 1]];
        $order = $this->api('POST', '/api/orders', ['tableId' => $table['id'], 'lines' => $lines]);
        self::assertSame(6_300, $order['total']);
        self::assertSame(6_300, $this->api('POST', '/api/till/sell', ['lines' => $lines, 'payment' => 'cash'])['total']);
        $shown = array_column($this->api('GET', '/api/till')['articles'], null, 'id')[$this->articles['Cappuccino']];
        self::assertSame([3_000, 2_400], [$shown['salePrice'], $shown['timedPrices'][0]['price']]);

        // Carte du client : le prix du moment, l'ancien barré, et la commande au prix vu
        $this->client->request('GET', $table['path'] ?? '/menu/t/'.basename((string) $table['url']));
        self::assertResponseIsSuccessful();
        $html = (string) $this->client->getResponse()->getContent();
        self::assertStringContainsString('<s>3,000</s>', $html);
        self::assertStringContainsString('data-price="2400"', $html);

        // La règle s'arrête : les ventes faites gardent leur prix, les suivantes reprennent celui de la carte
        $this->api('PUT', '/api/price-rules', ['rules' => []]);
        self::assertSame(6_300, $this->api('GET', '/api/tables/'.$table['id'].'/bill')['total']);
        self::assertSame(7_500, $this->api('POST', '/api/till/sell', ['lines' => $lines, 'payment' => 'cash'])['total']);
    }

    public function testRulesAreChecked(): void
    {
        $this->setUpCafe();
        foreach ([['days' => []], ['to' => '12:00'], ['percent' => 0], ['percent' => -95], ['articles' => [999_999]], ['name' => '']] as $wrong) {
            $this->api('PUT', '/api/price-rules', ['rules' => [$this->rule($wrong)]]);
            self::assertGreaterThanOrEqual(400, $this->client->getResponse()->getStatusCode(), json_encode($wrong));
        }
        self::assertSame([], $this->api('GET', '/api/price-rules')['rules']);
    }
}
