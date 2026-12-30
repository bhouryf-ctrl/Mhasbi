<?php

namespace App\Tests\Functional;

use App\Entity\Cafe;
use App\Entity\DiningTable;
use App\Entity\Employee;
use App\Entity\PlanningRules;
use App\Entity\Shift;
use App\Entity\StaffRequest;
use App\Entity\TableServer;
use App\Exception\BusinessRuleException;
use App\Service\Room\TableServers;
use Doctrine\ORM\EntityManagerInterface;

/** Serveurs proposés pour les tables : ceux qui travaillent ce jour-là, à ce service (07:00 – 15:00 puis 15:00 – 23:00). */
final class TableServersTest extends ApiTestCase
{
    private const DAY = '2027-03-10';

    private EntityManagerInterface $em;
    private TableServers $servers;
    private Cafe $cafe;
    private DiningTable $table;
    /** @var array<string, Employee> */
    private array $team = [];

    protected function setUp(): void
    {
        parent::setUp();
        $this->em = static::getContainer()->get(EntityManagerInterface::class);
        $this->servers = static::getContainer()->get(TableServers::class);
        $this->cafe = $this->em->find(Cafe::class, $this->createCafe()->getCafe()->getId());
        $rules = $this->em->getRepository(PlanningRules::class)->findOneBy(['cafe' => $this->cafe]) ?? new PlanningRules($this->cafe);
        $rules->update(PlanningRules::defaults(), 11, 48, 1);
        $this->em->persist($rules);
        $this->table = new DiningTable($this->cafe, 1);
        $this->em->persist($this->table);
        foreach (['Lotfi' => 'Cuisinier', 'Nour' => 'Serveuse', 'Rim' => 'Serveuse', 'Sami' => 'Serveur'] as $name => $role) {
            $this->team[$name] = new Employee($this->cafe, $name);
            $this->team[$name]->setPosts([$role]);
            $this->em->persist($this->team[$name]);
        }
        $this->em->flush();
    }

    private static function at(string $time, string $day = self::DAY): \DateTimeImmutable
    {
        return new \DateTimeImmutable("$day $time");
    }

    private function shift(string $name, int $from, int $to, string $day = self::DAY): Shift
    {
        $shift = new Shift($this->team[$name], new \DateTimeImmutable($day), $from * 60, $to % 24 * 60);
        $this->em->persist($shift);
        $this->em->flush();
        $this->servers->reset();

        return $shift;
    }

    private function give(string $name, string $service, string $time = '10:00', string $day = self::DAY): void
    {
        $this->servers->assign($this->table, $this->team[$name], $service, self::at($time, $day));
        $this->em->flush();
        $this->servers->reset();
    }

    private function who(string $time, string $day = self::DAY): ?string
    {
        return $this->servers->at($this->table, self::at($time, $day))?->getName();
    }

    /** @return array<string, string> nom => état à ce service */
    private function states(string $service, string $time = '10:00', string $day = self::DAY): array
    {
        return array_column(self::byName($this->servers->services($this->cafe, [$this->table], self::at($time, $day)), $service, 'key')['people'], 'state', 'name');
    }

    private function assertRefused(string $name, string $service, string $why): void
    {
        try {
            $this->servers->assign($this->table, $this->team[$name], $service, self::at('10:00'));
            self::fail("$name ne devait pas être accepté.");
        } catch (BusinessRuleException $e) {
            self::assertStringContainsString($why, $e->getMessage());
        }
    }

    public function testMorningPeopleCannotHaveAnEveningTableNorTheOpposite(): void
    {
        $this->shift('Sami', 7, 15);
        $this->shift('Nour', 15, 23);
        self::assertSame(['Nour' => 'busy', 'Rim' => 'free', 'Sami' => 'planned', 'Lotfi' => 'free'], $this->states('morning'));
        self::assertSame(['Nour' => 'planned', 'Rim' => 'free', 'Sami' => 'busy', 'Lotfi' => 'free'], $this->states('evening'));
        $this->assertRefused('Sami', 'evening', 'Sami travaille aujourd\'hui (07:00 – 15:00)');
        $this->assertRefused('Nour', 'morning', 'pas à ce service');

        // La table change de serveur avec le service, sans rien toucher
        $this->give('Sami', 'morning');
        $this->give('Nour', 'evening');
        self::assertSame(['Sami', 'Sami', 'Nour', 'Nour'], array_map($this->who(...), ['07:30', '14:59', '15:00', '22:00']));
        self::assertSame(2, \count($this->servers->ofDay($this->table, self::at('10:00'))));
        // Après minuit, le service du soir continue
        self::assertSame('Nour', $this->who('01:30', '2027-03-11'));
    }

    public function testMidnightDayChangeKeepsTheRunningNightShift(): void
    {
        $this->cafe->setDayEndsAt(0);
        $this->shift('Nour', 18, 26);
        $this->give('Nour', 'evening', '19:00');
        self::assertSame('Nour', $this->who('01:30', '2027-03-11'));
        $this->shift('Sami', 7, 15, '2027-03-11');
        self::assertNull($this->who('08:00', '2027-03-11'), 'le lendemain matin, elle ne travaille plus');
    }

    public function testPersonStillOnDutyKeepsTheTableUntilTheEndOfTheShift(): void
    {
        $this->shift('Sami', 7, 17);
        $this->give('Sami', 'morning');
        self::assertSame('busy', $this->states('evening')['Sami']);
        self::assertSame(['Sami', null], [$this->who('16:30'), $this->who('17:00')]);
        // … sauf si le gérant a donné la table à quelqu'un d'autre pour le soir
        $this->shift('Nour', 15, 23);
        $this->give('Nour', 'evening');
        self::assertSame('Nour', $this->who('16:30'));
    }

    public function testLongShiftCoversBothServicesAndSplitShiftToo(): void
    {
        $this->shift('Sami', 11, 19);
        $this->shift('Rim', 8, 12);
        $this->shift('Rim', 19, 23);
        foreach (['morning', 'evening'] as $service) {
            self::assertSame(['planned', 'planned'], [$this->states($service)['Sami'], $this->states($service)['Rim']]);
        }
    }

    public function testAbsentOrOnLeaveIsNeitherOfferedNorCredited(): void
    {
        $sami = $this->shift('Sami', 7, 15);
        $this->shift('Rim', 7, 15);
        $this->give('Sami', 'morning');
        self::assertSame('Sami', $this->who('10:00'));
        $sami->setAttendance('absent');
        $leave = new StaffRequest($this->cafe, null, $this->team['Rim'], 'Rim', StaffRequest::LEAVE, self::at('00:00'), self::at('00:00'), null);
        $leave->decide(StaffRequest::APPROVED, null, null);
        $this->em->persist($leave);
        $this->em->flush();
        $this->servers->reset();
        self::assertNull($this->who('10:00'));
        self::assertSame(['away', 'away'], [$this->states('morning')['Sami'], $this->states('morning')['Rim']]);
        $this->assertRefused('Sami', 'morning', 'ne travaille pas');
        $this->assertRefused('Rim', 'morning', 'ne travaille pas');
        $view = $this->servers->services($this->cafe, [$this->table], self::at('10:00'))[0];
        self::assertSame([$this->table->getId() => 'Sami'], (array) $view['usual'], 'le gérant voit à qui était la table');
    }

    public function testWithoutAnyPlanningTheWholeTeamIsOfferedAndTheTableKeepsItsServer(): void
    {
        self::assertSame(['open'], array_values(array_unique($this->states('morning'))));
        $this->give('Sami', 'morning');
        self::assertSame(['Sami', 'Sami'], [$this->who('10:00'), $this->who('20:00')]);
        self::assertSame('Sami', $this->who('10:00', '2027-03-15'));
        // Laisser la table sans serveur le soir est un vrai choix
        $this->servers->assign($this->table, null, 'evening', self::at('10:00'));
        self::assertSame(['Sami', null], [$this->who('10:00'), $this->who('20:00')]);
    }

    public function testKitchenOnlyPlanningDoesNotEmptyTheRoom(): void
    {
        $this->shift('Lotfi', 7, 15);
        self::assertSame('open', $this->states('morning')['Sami']);
        $this->give('Sami', 'morning');
        self::assertSame('Sami', $this->who('10:00'));
    }

    public function testReplacementKeepsTheTablesForTheDayOnly(): void
    {
        $this->shift('Sami', 7, 15);
        $this->shift('Sami', 7, 15, '2027-03-11');
        $this->give('Rim', 'morning');
        self::assertSame('Rim', $this->who('10:00'));
        self::assertNull($this->who('10:00', '2027-03-11'));
        // Le jour où elle est au planning, elle retrouve ses tables
        $this->shift('Rim', 7, 15, '2027-03-12');
        self::assertSame('Rim', $this->who('10:00', '2027-03-12'));
    }

    public function testAssignmentsMadeBeforeServicesFollowThePlanning(): void
    {
        $row = new TableServer($this->table, TableServer::ALL_DAY);
        $row->assign($this->team['Sami'], self::at('00:00', '2027-01-01'));
        $this->em->persist($row);
        $this->em->flush();
        self::assertSame(['Sami', 'Sami'], [$this->who('10:00'), $this->who('20:00')], 'sans planning, rien ne change');
        $this->shift('Sami', 15, 23);
        self::assertSame([null, 'Sami'], [$this->who('10:00'), $this->who('20:00')]);
    }

    public function testApiRefusesTheWrongServiceAndSavesBothServicesTogether(): void
    {
        $this->loginAs($this->em->getRepository(\App\Entity\User::class)->findOneBy(['cafe' => $this->cafe]));
        $today = $this->cafe->businessDay()->format('Y-m-d');
        $this->shift('Sami', 7, 15, $today);
        $this->shift('Nour', 15, 23, $today);
        $row = fn (string $name, string $service): array => ['tableId' => $this->table->getId(), 'service' => $service, 'serverId' => $this->team[$name]->getId()];
        $error = $this->api('PUT', '/api/tables/servers', ['assignments' => [$row('Sami', 'morning'), $row('Sami', 'evening')]]);
        self::assertResponseStatusCodeSame(422);
        self::assertStringContainsString('Sami travaille', json_encode($error, \JSON_UNESCAPED_UNICODE));
        self::assertEmpty((array) $this->api('GET', '/api/tables')['services'][0]['assigned'], 'tout ou rien');

        $data = $this->api('PUT', '/api/tables/servers', ['assignments' => [$row('Sami', 'morning'), $row('Nour', 'evening')]]);
        self::assertResponseIsSuccessful();
        $id = (string) $this->table->getId();
        self::assertSame([$this->team['Sami']->getId(), $this->team['Nour']->getId()], [$data['services'][0]['assigned'][$id], $data['services'][1]['assigned'][$id]]);
        self::assertCount(1, $data['servers'], 'au service en cours, une seule personne travaille');
        self::assertSame($data['tables'][0]['server'], $data['servers'][0]['name']);

        // Le dessin du plan renvoyé tel quel par une version d'avant ne change ni ne bloque rien
        $other = $data['servers'][0]['name'] === 'Sami' ? 'Nour' : 'Sami';
        $plan = $this->api('PUT', '/api/tables/plan', ['tables' => [['id' => $this->table->getId(), 'number' => 1, 'x' => 0, 'y' => 0, 'serverId' => $this->team[$other]->getId()], ['number' => 2, 'x' => 3, 'y' => 0, 'serverId' => $data['servers'][0]['id']]]]);
        self::assertResponseIsSuccessful();
        self::assertSame([$data['servers'][0]['name'], $data['servers'][0]['name']], array_column($plan['tables'], 'server'));
    }
}
