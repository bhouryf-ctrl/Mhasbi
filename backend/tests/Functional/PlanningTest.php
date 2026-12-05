<?php

namespace App\Tests\Functional;

final class PlanningTest extends ApiTestCase
{
    private function employee(string $name, ?int $hours = null): int
    {
        return $this->api('POST', '/api/employees', ['name' => $name, 'role' => 'Serveur', 'weeklyHours' => $hours])['id'];
    }

    public function testWeekPlanningWithHoursAndOvernightShifts(): void
    {
        $this->loginAs($this->createCafe());
        $sami = $this->employee('Sami', 10);
        $amira = $this->employee('Amira');

        $this->api('POST', '/api/shifts', ['employeeId' => $sami, 'date' => '2026-12-07', 'start' => '07:00', 'end' => '15:00']);
        self::assertResponseStatusCodeSame(201);
        $night = $this->api('POST', '/api/shifts', ['employeeId' => $sami, 'date' => '2026-12-08', 'start' => '18:00', 'end' => '01:30', 'note' => 'Match']);
        self::assertTrue($night['overnight']);
        self::assertSame(450, $night['minutes']);
        $this->api('POST', '/api/shifts', ['employeeId' => $amira, 'date' => '2026-12-13', 'start' => '15:00', 'end' => '23:00']);

        // N'importe quel jour de la semaine donne la semaine du lundi au dimanche
        $week = $this->api('GET', '/api/planning?week=2026-12-10');
        self::assertSame(['2026-12-07', '2026-12-13'], [$week['weekStart'], $week['weekEnd']]);
        self::assertCount(3, $week['shifts']);
        self::assertSame(480 + 450 + 480, $week['totalMinutes']);
        self::assertSame(930, self::byName($week['employees'], 'Sami')['plannedMinutes']);
        self::assertSame(['Sami : 15 h 30 prévues pour 10 h au contrat.'], $week['warnings']);
    }

    public function testAnEmployeeCannotWorkTwoShiftsAtOnce(): void
    {
        $this->loginAs($this->createCafe());
        $sami = $this->employee('Sami');
        $this->api('POST', '/api/shifts', ['employeeId' => $sami, 'date' => '2026-12-07', 'start' => '18:00', 'end' => '02:00']);

        // Le service de nuit déborde sur le lendemain matin
        $result = $this->api('POST', '/api/shifts', ['employeeId' => $sami, 'date' => '2026-12-08', 'start' => '01:00', 'end' => '08:00']);
        self::assertResponseStatusCodeSame(422);
        self::assertSame('Sami travaille déjà de 18:00 à 02:00 ce jour-là.', $result['errors'][0]);

        $this->api('POST', '/api/shifts', ['employeeId' => $sami, 'date' => '2026-12-08', 'start' => '02:00', 'end' => '08:00']);
        self::assertResponseStatusCodeSame(201);

        $this->api('POST', '/api/shifts', ['employeeId' => $sami, 'date' => '2026-12-09', 'start' => '25:00', 'end' => '08:00']);
        self::assertResponseStatusCodeSame(422);
    }

    public function testCopyLastWeekAndEditOrRemoveShifts(): void
    {
        $this->loginAs($this->createCafe());
        $sami = $this->employee('Sami');
        $left = $this->employee('Karim');
        $this->api('POST', '/api/shifts', ['employeeId' => $sami, 'date' => '2026-12-07', 'start' => '07:00', 'end' => '15:00']);
        $this->api('POST', '/api/shifts', ['employeeId' => $left, 'date' => '2026-12-09', 'start' => '07:00', 'end' => '15:00']);
        // Karim a quitté l'équipe : il n'est pas recopié, mais reste dans l'ancien planning
        $this->api('PUT', '/api/employees/'.$left, ['name' => 'Karim', 'active' => false]);

        self::assertSame(1, $this->api('POST', '/api/planning/copy', ['from' => '2026-12-07', 'to' => '2026-12-14'])['copied']);
        $next = $this->api('GET', '/api/planning?week=2026-12-14');
        self::assertSame([['2026-12-14', '07:00']], array_map(static fn ($s) => [$s['date'], $s['start']], $next['shifts']));
        self::assertSame(['Karim', 'Sami'], array_column($this->api('GET', '/api/planning?week=2026-12-07')['employees'], 'name'));

        // Semaine déjà remplie : confirmation demandée
        $this->api('POST', '/api/planning/copy', ['from' => '2026-12-07', 'to' => '2026-12-14']);
        self::assertResponseStatusCodeSame(422);
        $this->api('POST', '/api/planning/copy', ['from' => '2026-12-07', 'to' => '2026-12-14', 'replace' => true]);
        self::assertResponseIsSuccessful();

        $id = $this->api('GET', '/api/planning?week=2026-12-14')['shifts'][0]['id'];
        self::assertSame('16:00', $this->api('PUT', '/api/shifts/'.$id, ['date' => '2026-12-15', 'start' => '08:00', 'end' => '16:00'])['end']);
        $this->api('DELETE', '/api/shifts/'.$id);
        self::assertSame([], $this->api('GET', '/api/planning?week=2026-12-14')['shifts']);
    }

    public function testPlanningsAreIsolatedBetweenEstablishments(): void
    {
        $this->loginAs($this->createCafe('Café A'));
        $sami = $this->employee('Sami');
        $this->loginAs($this->createCafe('Café B'));
        $this->api('POST', '/api/shifts', ['employeeId' => $sami, 'date' => '2026-12-07', 'start' => '07:00', 'end' => '15:00']);
        self::assertResponseStatusCodeSame(404);
        self::assertSame([], $this->api('GET', '/api/employees'));
    }
}
