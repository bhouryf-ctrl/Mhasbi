<?php

namespace App\Tests\Functional;

use App\Entity\User;
use Doctrine\DBAL\Connection;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Journal de caisse : tout s'y ajoute, rien ne s'y change, et la clôture Z en fait les totaux.
 */
final class FiscalTest extends ApiTestCase
{
    private User $owner;
    private int $coffee;

    protected function setUp(): void
    {
        parent::setUp();
        $this->loginAs($this->owner = $this->createCafe('Café Z'));
        $this->api('PATCH', '/api/settings', ['salesMode' => 'room']);
        $this->coffee = array_column($this->api('GET', '/api/articles'), 'id', 'name')['Expresso'];
        $this->api('PATCH', '/api/articles/'.$this->coffee, ['salePrice' => 1_500, 'vatRate' => 7]);
    }

    private function sell(int $quantity, string $payment = 'cash'): array
    {
        return $this->api('POST', '/api/till/sell', ['payment' => $payment, 'lines' => [['articleId' => $this->coffee, 'quantity' => $quantity]]]);
    }

    private function db(): Connection
    {
        return static::getContainer()->get(EntityManagerInterface::class)->getConnection();
    }

    public function testEveryOperationIsWrittenAndClosed(): void
    {
        $a = $this->sell(2);
        self::assertResponseStatusCodeSame(201);
        $b = $this->sell(4);
        $this->api('POST', "/api/till/tickets/{$b['id']}/payment", ['payment' => 'card']);
        self::assertResponseIsSuccessful();
        $c = $this->sell(1);
        $this->api('POST', "/api/till/tickets/{$c['id']}/cancel", ['reason' => 'Erreur']);
        // Une table : commandée, corrigée, puis réglée moitié espèces, moitié carte
        $table = $this->api('PUT', '/api/tables', ['count' => 1])['tables'][0]['id'];
        $this->api('POST', '/api/orders', ['tableId' => $table, 'lines' => [['articleId' => $this->coffee, 'quantity' => 2]]]);
        $this->api('POST', "/api/tables/$table/bill", ['payments' => [['method' => 'cash', 'amount' => 1_500], ['method' => 'card', 'amount' => 1_500]]]);
        self::assertResponseIsSuccessful();

        $view = $this->api('GET', '/api/fiscal');
        self::assertSame(['sale', 'order', 'cancel', 'sale', 'payment_change', 'sale', 'sale'], array_column($view['entries'], 'type'));
        self::assertSame(range(7, 1), array_column($view['entries'], 'seq'));
        self::assertSame('Erreur', $view['entries'][2]['reason']);

        $z = $this->api('POST', '/api/fiscal/close');
        self::assertResponseStatusCodeSame(201);
        self::assertSame([1, 13_500, 4, 1_500, 1, 12_000, 12_000], [$z['number'], $z['sales'], $z['salesCount'], $z['cancelled'], $z['cancelledCount'], $z['net'], $z['grandTotal']]);
        self::assertSame(['cash' => 4_500, 'card' => 7_500], $z['methods']);
        self::assertSame([['rate' => 7, 'base' => 11_215, 'tax' => 785]], $z['vat']);
        $this->rawGet("/api/fiscal/closings/{$z['seq']}/ticket");
        self::assertStringContainsString('non fiscal', (string) $this->client->getResponse()->getContent());

        // Rien de nouveau : pas de deuxième Z vide
        $this->api('POST', '/api/fiscal/close');
        self::assertResponseStatusCodeSame(422);
        // Ticket clôturé : son paiement ne change plus, mais il s'annule, dans la clôture suivante
        $this->api('POST', "/api/till/tickets/{$a['id']}/payment", ['payment' => 'card']);
        self::assertResponseStatusCodeSame(422);
        $this->api('POST', "/api/till/tickets/{$a['id']}/cancel", ['reason' => 'Client mécontent']);
        self::assertResponseIsSuccessful();
        $z = $this->api('POST', '/api/fiscal/close');
        self::assertSame([2, -3_000, 9_000], [$z['number'], $z['net'], $z['grandTotal']]);
        self::assertSame(['ok' => true, 'count' => 10, 'problems' => []], array_diff_key($this->api('GET', '/api/fiscal/verify'), ['lastHash' => 1]));
        $this->rawGet('/api/fiscal/export');
        self::assertStringContainsString($z['hash'], (string) $this->client->getResponse()->getContent());
    }

    public function testServedOrdersCountOnce(): void
    {
        $table = $this->api('PUT', '/api/tables', ['count' => 1])['tables'][0]['id'];
        $order = $this->api('POST', '/api/orders', ['tableId' => $table, 'lines' => [['articleId' => $this->coffee, 'quantity' => 2]]])['id'];
        $this->api('POST', "/api/orders/$order/served", ['payment' => 'card']);
        self::assertResponseIsSuccessful();
        self::assertSame([['card' => 3_000], 0], [$this->api('GET', '/api/fiscal')['current']['methods'], $this->api('GET', '/api/fiscal')['current']['paymentChanges']]);
        self::assertSame(3_000, $this->api('GET', '/api/closures')[0]['cardAmount']);
        $this->api('POST', "/api/orders/$order/payment", ['payment' => 'cash']);
        $now = $this->api('GET', '/api/fiscal')['current'];
        self::assertSame([['cash' => 3_000], 1, 3_000], [$now['methods'], $now['paymentChanges'], $now['net']]);
        $this->api('POST', "/api/orders/$order/cancel", ['reason' => 'Erreur']);
        self::assertSame(0, $this->api('GET', '/api/fiscal')['current']['net']);
    }

    public function testTheDatabaseRefusesChangesAndTamperingShows(): void
    {
        $this->sell(2);
        $cafe = $this->owner->getCafe()->getId();
        foreach (["UPDATE fiscal_entry SET amount = 1 WHERE cafe_id = $cafe", "DELETE FROM fiscal_entry WHERE cafe_id = $cafe"] as $sql) {
            $this->db()->executeStatement('SAVEPOINT avant');
            try {
                $this->db()->executeStatement($sql);
                self::fail('Le journal a accepté : '.$sql);
            } catch (\Doctrine\DBAL\Exception $e) {
                self::assertStringContainsString('journal de caisse', $e->getMessage());
            }
            $this->db()->executeStatement('ROLLBACK TO SAVEPOINT avant');
        }
        // Ticket changé directement dans la base : le contrôle le voit
        $this->db()->executeStatement("UPDATE register_ticket SET total = 1 WHERE cafe_id = $cafe");
        $check = $this->api('GET', '/api/fiscal/verify');
        self::assertFalse($check['ok']);
        self::assertStringContainsString('C-000001', $check['problems'][0]);
        // Quelqu'un qui débranche la protection laisse une chaîne cassée
        $this->db()->executeStatement('ALTER TABLE fiscal_entry DISABLE TRIGGER fiscal_entry_locked');
        $this->db()->executeStatement("UPDATE fiscal_entry SET amount = 1 WHERE cafe_id = $cafe");
        $this->db()->executeStatement('ALTER TABLE fiscal_entry ENABLE TRIGGER fiscal_entry_locked');
        self::assertStringContainsString('n° 1 a été modifiée', $this->api('GET', '/api/fiscal/verify')['problems'][0]);
    }

    public function testTillSalesAreNotReopened(): void
    {
        $this->sell(2);
        $sale = $this->api('GET', '/api/closures')[0]['id'];
        $this->api('POST', "/api/closures/$sale/reopen");
        self::assertResponseStatusCodeSame(422);
        $this->api('DELETE', "/api/closures/$sale");
        self::assertResponseStatusCodeSame(422);
    }
}
