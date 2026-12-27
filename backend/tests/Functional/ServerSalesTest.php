<?php

namespace App\Tests\Functional;

use App\Entity\Cafe;
use App\Entity\User;
use Doctrine\ORM\EntityManagerInterface;

/** Tables affectées à un serveur, et chiffre d'affaires de chacun. */
final class ServerSalesTest extends ApiTestCase
{
    private User $owner;
    private int $steak;
    /** @var list<array<string, mixed>> */
    private array $tables;
    /** @var array<string, int> */
    private array $team;

    protected function setUp(): void
    {
        parent::setUp();
        $this->owner = $this->createCafe('Chez les serveurs');
        $this->loginAs($this->owner);
        $this->steak = $this->api('POST', '/api/articles', ['name' => 'Steak', 'category' => 'Plats', 'salePrice' => 25_000])['id'];
        $this->tables = $this->api('PUT', '/api/tables', ['count' => 4])['tables'];
        foreach (['Amine' => 'Cuisinier', 'Sami' => 'Serveur', 'Nour' => 'Serveuse'] as $name => $role) {
            $this->team[$name] = $this->api('POST', '/api/employees', ['name' => $name, 'role' => $role])['id'];
        }
    }

    /** @param array<int, ?string> $who numéro de table => nom */
    private function assign(array $who): array
    {
        $rows = [];
        foreach ($who as $number => $name) {
            $rows[] = ['tableId' => $this->tables[$number - 1]['id'], 'serverId' => null === $name ? null : $this->team[$name]];
        }
        $data = $this->api('PUT', '/api/tables/servers', ['assignments' => $rows]);
        self::assertResponseIsSuccessful();

        return $data;
    }

    private function sell(int $number, int $quantity): array
    {
        $order = $this->api('POST', '/api/orders', ['tableId' => $this->tables[$number - 1]['id'], 'lines' => [['articleId' => $this->steak, 'quantity' => $quantity]]]);
        self::assertResponseStatusCodeSame(201);

        return $order;
    }

    /** @return array<string, int> nom => chiffre d'affaires */
    private function revenues(array $report): array
    {
        return array_column($report['servers'], 'revenue', 'name');
    }

    public function testEachSaleStaysWithTheServerWhoHadTheTable(): void
    {
        $data = $this->assign([1 => 'Sami', 2 => 'Sami', 3 => 'Nour']);
        self::assertSame(['Sami', 'Sami', 'Nour', null], array_column($data['tables'], 'server'));
        self::assertSame(['Nour', 'Sami', 'Amine'], array_column($data['servers'], 'name'), 'les serveurs d\'abord');

        self::assertSame('Sami', $this->sell(1, 2)['server']);
        $this->sell(3, 1);
        $this->sell(4, 3);

        // La table 1 passe à Nour : la vente déjà faite reste à Sami, la suivante est à Nour
        $this->assign([1 => 'Nour']);
        $this->sell(1, 1);
        $report = $this->api('GET', '/api/analytics/servers?period=day');
        self::assertResponseIsSuccessful();
        self::assertSame(['Nour' => 50_000, 'Sami' => 50_000], $this->revenues($report));
        self::assertSame([2, 1], array_column($report['servers'], 'orders'));
        self::assertSame([25_000, 50_000], array_column($report['servers'], 'average'));
        self::assertSame([['Table 1', 'Table 3'], ['Table 2']], array_column($report['servers'], 'tables'));
        self::assertSame(['revenue' => 75_000, 'orders' => 1], $report['unassigned'], 'table 4, sans serveur : à personne');
        self::assertSame(100_000, $report['served']);

        // Même total que les autres analyses
        $all = $this->api('GET', '/api/analytics/compare?period=day&date='.$report['from'])['a']['revenue'];
        self::assertSame($all, $report['served'] + $report['unassigned']['revenue'] + $report['withoutTable']);
        foreach (['week', 'month'] as $period) {
            self::assertSame(['Nour' => 50_000, 'Sami' => 50_000], $this->revenues($this->api('GET', '/api/analytics/servers?period='.$period)));
        }
        self::assertSame([50_000, 50_000], array_column($this->api('GET', '/api/analytics/servers?period=day&date='.(new \DateTimeImmutable($report['from']))->modify('+7 days')->format('Y-m-d'))['servers'], 'previous'));
    }

    public function testMovedCancelledAndTillSalesAreNotCountedForTheWrongServer(): void
    {
        $this->assign([1 => 'Sami', 2 => 'Nour']);
        $this->sell(1, 1);
        $cancelled = $this->sell(2, 4);
        $this->api('POST', '/api/orders/'.$cancelled['id'].'/cancel', ['reason' => 'erreur']);
        self::assertResponseIsSuccessful();
        // Les clients de Sami s'installent à une table de Nour : ce qu'ils avaient commandé reste à Sami
        $this->api('POST', '/api/tables/'.$this->tables[0]['id'].'/move', ['toTableId' => $this->tables[1]['id']]);
        self::assertResponseIsSuccessful();
        self::assertSame(['Sami' => 25_000, 'Nour' => 0], $this->revenues($this->api('GET', '/api/analytics/servers')));
    }

    public function testLeavingTheTeamOrRemovingTheTableFreesItButKeepsPastSales(): void
    {
        $this->assign([1 => 'Sami', 2 => 'Nour']);
        $this->sell(1, 1);
        $this->api('PUT', '/api/employees/'.$this->team['Sami'], ['name' => 'Sami', 'active' => false]);
        self::assertResponseIsSuccessful();
        self::assertNull($this->api('GET', '/api/tables')['tables'][0]['server']);
        $this->sell(1, 1);
        $report = $this->api('GET', '/api/analytics/servers');
        self::assertSame(['Sami' => 25_000, 'Nour' => 0], $this->revenues($report));
        self::assertSame(25_000, $report['unassigned']['revenue']);

        // Table retirée puis remise : elle revient sans serveur
        $this->api('PUT', '/api/tables', ['count' => 1]);
        self::assertNull($this->api('PUT', '/api/tables', ['count' => 4])['tables'][1]['server']);
    }

    public function testPlanKeepsTheServerUnlessItIsSent(): void
    {
        $this->assign([1 => 'Sami']);
        $row = ['id' => $this->tables[0]['id'], 'number' => 1, 'x' => 0, 'y' => 0, 'seats' => 4];
        self::assertSame('Sami', $this->api('PUT', '/api/tables/plan', ['tables' => [$row]])['tables'][0]['server']);
        self::assertSame('Nour', $this->api('PUT', '/api/tables/plan', ['tables' => [$row + ['serverId' => $this->team['Nour']]]])['tables'][0]['server']);
        self::assertNull($this->api('PUT', '/api/tables/plan', ['tables' => [$row + ['serverId' => null]]])['tables'][0]['server']);
    }

    public function testForeignPeopleTablesAndRolesAreRefused(): void
    {
        $mine = $this->tables[0]['id'];
        $sami = $this->team['Sami'];
        $this->loginAs($this->createCafe('Voisin'));
        $theirs = $this->api('PUT', '/api/tables', ['count' => 1])['tables'][0]['id'];
        $this->api('PUT', '/api/tables/servers', ['assignments' => [['tableId' => $theirs, 'serverId' => $sami]]]);
        self::assertResponseStatusCodeSame(422);
        $this->api('PUT', '/api/tables/servers', ['assignments' => [['tableId' => $mine, 'serverId' => null]]]);
        self::assertResponseStatusCodeSame(422);

        // Gérant sans accès aux montants, puis employé
        $this->loginAs($this->owner);
        foreach (['manager' => [200, 403], 'employee' => [403, 403]] as $role => $codes) {
            $this->loginAs($this->owner);
            $em = static::getContainer()->get(EntityManagerInterface::class);
            $em->find(Cafe::class, $this->owner->getCafe()->getId())->setManagerSeesMoney(false);
            $em->flush();
            $email = $role.bin2hex(random_bytes(3)).'@example.test';
            $password = $this->api('POST', '/api/accounts', ['email' => $email, 'name' => $role, 'role' => $role])['temporaryPassword'];
            $this->logout();
            $this->useToken($this->api('POST', '/api/login', ['email' => $email, 'password' => $password])['token']);
            $this->api('PATCH', '/api/me', ['currentPassword' => $password, 'newPassword' => $password.'-perso']);
            $this->api('PUT', '/api/tables/servers', ['assignments' => [['tableId' => $mine, 'serverId' => $sami]]]);
            self::assertResponseStatusCodeSame($codes[0], $role);
            $this->api('GET', '/api/analytics/servers');
            self::assertResponseStatusCodeSame($codes[1], $role);
        }
        self::assertSame([], $this->api('GET', '/api/tables')['servers'], 'un employé ne reçoit pas la liste de l\'équipe');
    }
}
