<?php

namespace App\Tests\Functional;

/** Tables sans internet : la commande et l'encaissement arrivent plus tard, une seule fois, au prix de l'heure où ils ont été faits. */
final class OfflineTablesTest extends ApiTestCase
{
    /** @var array<string, int> */
    private array $articles;

    private int $table;

    private function setUpCafe(): void
    {
        $this->loginAs($this->createCafe('Café des Arts'));
        $this->articles = array_column($this->api('GET', '/api/articles'), 'id', 'name');
        $this->api('PATCH', '/api/articles/'.$this->articles['Cappuccino'], ['salePrice' => 3_000]);
        $this->api('PATCH', '/api/settings', ['salesMode' => 'room']);
        $this->table = $this->api('PUT', '/api/tables', ['count' => 2])['tables'][0]['id'];
        self::assertResponseIsSuccessful();
    }

    private function order(string $ref, array $more = []): array
    {
        return $this->api('POST', '/api/orders', $more + ['tableId' => $this->table, 'clientRef' => $ref, 'lines' => [['articleId' => $this->articles['Cappuccino'], 'quantity' => 2]]]);
    }


    public function testAnOrderAndItsPaymentArriveLateAndCountOnce(): void
    {
        $this->setUpCafe();
        $at = (new \DateTimeImmutable('-1 minute'))->format(\DATE_ATOM);
        $first = $this->order('tel-1', ['takenAt' => $at, 'guests' => 3]);
        self::assertResponseIsSuccessful();
        self::assertSame('tel-1', $first['clientRef']);
        self::assertStringStartsWith('Prise sans internet à ', $first['adjustments'][0]);
        self::assertSame($first['id'], $this->order('tel-1', ['takenAt' => $at])['id']);

        // Une autre commande arrive entre-temps, d'un autre appareil : elle reste à régler
        $other = $this->order('tel-2');
        $pay = ['orderRefs' => ['tel-1'], 'payRef' => 'pay-1', 'payments' => [['method' => 'cash', 'amount' => 4_000], ['method' => 'card', 'amount' => 2_000]]];
        self::assertSame(6_000, $this->api('POST', "/api/tables/{$this->table}/bill", $pay)['paidTotal']);
        self::assertSame(6_000, $this->api('POST', "/api/tables/{$this->table}/bill", $pay)['paidTotal']);
        self::assertResponseIsSuccessful();
        self::assertNotNull(array_column($this->api('GET', '/api/orders'), 'servedAt', 'id')[$first['id']]);
        $bill = $this->api('GET', "/api/tables/{$this->table}/bill");
        self::assertSame([$other['id']], array_column($bill['orders'], 'id'));

        // Encaissée aussi depuis un autre appareil : refusé, jamais compté deux fois
        $error = $this->api('POST', "/api/tables/{$this->table}/bill", ['payRef' => 'pay-2', 'orders' => [$first['id']]] + $pay);
        self::assertResponseStatusCodeSame(422);
        self::assertStringContainsString('déjà réglé', json_encode($error, \JSON_UNESCAPED_UNICODE));
        // Commande jamais reçue
        $this->api('POST', "/api/tables/{$this->table}/bill", ['orderRefs' => ['tel-9'], 'payRef' => 'pay-3'] + $pay);
        self::assertResponseStatusCodeSame(422);
        // Somme fausse : rien n'est encaissé
        $this->api('POST', "/api/tables/{$this->table}/bill", ['orders' => [$other['id']], 'payRef' => 'pay-4', 'payments' => [['method' => 'cash', 'amount' => 1_000]]]);
        self::assertResponseStatusCodeSame(422);
        self::assertSame(6_000, $this->api('GET', "/api/tables/{$this->table}/bill")['total']);
        self::assertSame(6_000, $this->api('POST', "/api/tables/{$this->table}/bill", ['orders' => [$other['id']], 'payRef' => 'pay-4', 'payments' => [['method' => 'cash', 'amount' => 6_000]]])['paidTotal']);
    }

    public function testALateOrderPassesWhateverChangedSince(): void
    {
        $this->setUpCafe();
        $at = new \DateTimeImmutable('-1 minute');
        // L'article manque depuis : il est déjà servi, la commande passe ; une commande faite maintenant est refusée
        $this->api('PUT', '/api/articles/'.$this->articles['Cappuccino'].'/availability', ['state' => 'off']);
        self::assertResponseIsSuccessful();
        $this->order('tel-1');
        self::assertResponseStatusCodeSame(422);
        self::assertSame(6_000, $this->order('tel-1', ['takenAt' => $at->format(\DATE_ATOM)])['total']);

        // Journée clôturée après la commande : elle y entre encore ; après, non
        $this->api('POST', '/api/day/close');
        self::assertResponseIsSuccessful();
        $this->order('tel-2', ['takenAt' => $at->format(\DATE_ATOM)]);
        self::assertResponseIsSuccessful();
        sleep(1);
        $this->order('tel-3', ['takenAt' => (new \DateTimeImmutable())->format(\DATE_ATOM)]);
        self::assertResponseStatusCodeSame(422);
        // Une heure impossible ne sert pas à contourner la clôture
        $this->order('tel-4', ['takenAt' => (new \DateTimeImmutable('-5 days'))->format(\DATE_ATOM)]);
        self::assertResponseStatusCodeSame(422);
    }
}
