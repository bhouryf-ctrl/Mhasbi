<?php

namespace App\Tests\Functional;

final class PlanningGeneratorTest extends ApiTestCase
{
    public function testMonthIsGeneratedFromRulesAndSituations(): void
    {
        $this->loginAs($this->createCafe());
        $first = new \DateTimeImmutable('first day of +2 months');
        $month = $first->format('Y-m');
        $monday = $first->modify('monday this week')->modify('+7 days');
        $sunday = $monday->modify('+6 days')->format('Y-m-d');
        $slots = 2 * (int) $first->format('t');

        // Règles par défaut proposées : matin et soir
        $rules = $this->api('GET', '/api/planning/rules');
        self::assertSame(['Matin', 'Soir'], array_column($rules['shifts'], 'label'));

        // Un service par jour, une personne le matin et une le soir, deux jours de repos
        $rules = $this->api('PUT', '/api/planning/rules', [
            'shifts' => [
                ['label' => 'Matin', 'start' => '07:00', 'end' => '14:00', 'kind' => 'morning', 'staff' => [1, 1, 1, 1, 1, 1, 1]],
                ['label' => 'Soir', 'start' => '15:00', 'end' => '23:00', 'kind' => 'evening', 'staff' => [1, 1, 1, 1, 1, 1, 1]],
            ],
            'minRestHours' => 11, 'maxWeeklyHours' => 48, 'restDaysPerWeek' => 2,
        ]);
        self::assertSame(2, $rules['restDaysPerWeek']);
        $this->api('PUT', '/api/planning/rules', ['shifts' => [['label' => 'X', 'start' => '07:00', 'end' => '14:00', 'kind' => 'morning', 'staff' => [1, 1]]]]);
        self::assertResponseStatusCodeSame(422);

        // Mère de deux enfants qui préfère le matin, salarié qui habite loin, étudiant disponible le soir
        $leila = $this->api('POST', '/api/employees', ['name' => 'Leila', 'weeklyHours' => 40, 'children' => 2, 'preferredShift' => 'morning', 'restDays' => [7]]);
        self::assertSame([2, 'morning', [7]], [$leila['children'], $leila['preferredShift'], $leila['restDays']]);
        $karim = $this->api('POST', '/api/employees', ['name' => 'Karim', 'weeklyHours' => 40, 'livesFar' => true]);
        $omar = $this->api('POST', '/api/employees', ['name' => 'Omar', 'weeklyHours' => 40, 'preferredShift' => 'evening']);
        $this->api('POST', '/api/employees', ['name' => 'Ancien', 'active' => false]);

        // À trois, quelqu'un doit forcément céder : c'est signalé
        $tight = $this->api('POST', '/api/planning/generate', ['month' => $month, 'dryRun' => true]);
        self::assertNotEmpty(array_filter($tight['warnings'], static fn ($w) => str_contains($w, 'préférence') || str_contains($w, 'habite loin')));

        $sonia = $this->api('POST', '/api/employees', ['name' => 'Sonia', 'weeklyHours' => 30]);

        // Aperçu sans enregistrer
        $preview = $this->api('POST', '/api/planning/generate', ['month' => $month, 'dryRun' => true]);
        self::assertSame([false, $slots], [$preview['saved'], $preview['created'] + $preview['unfilled']]);
        self::assertCount(0, $this->api('GET', '/api/planning?week='.$first->format('Y-m-d'))['shifts']);

        $result = $this->api('POST', '/api/planning/generate', ['month' => $month]);
        self::assertResponseStatusCodeSame(201);
        self::assertSame($slots, $result['created'] + $result['unfilled']);
        self::assertCount(4, $result['employees']);
        self::assertSame(0, $result['unfilled']);

        $week = $this->api('GET', '/api/planning?week='.$monday->format('Y-m-d'))['shifts'];
        $byEmployee = [];
        foreach ($week as $s) {
            $byEmployee[$s['employeeId']][] = $s;
        }
        // Leila : le matin seulement, jamais le dimanche
        foreach ($byEmployee[$leila['id']] as $s) {
            self::assertSame('07:00', $s['start']);
            self::assertNotSame($sunday, $s['date']);
        }
        // Omar : le soir
        self::assertSame(['15:00'], array_values(array_unique(array_column($byEmployee[$omar['id']], 'start'))));
        // Personne plus de 5 jours dans la semaine
        foreach ($byEmployee as $shifts) {
            self::assertLessThanOrEqual(5, \count($shifts));
        }
        // Karim : jamais la fermeture
        foreach ($byEmployee[$karim['id']] ?? [] as $s) {
            self::assertSame('07:00', $s['start']);
        }
        self::assertArrayHasKey($sonia['id'], $byEmployee);

        // Mois déjà planifié : confirmation demandée, puis remplacement
        $refused = $this->api('POST', '/api/planning/generate', ['month' => $month]);
        self::assertResponseStatusCodeSame(422);
        self::assertStringContainsString('Confirmez', $refused['errors'][0]);
        $again = $this->api('POST', '/api/planning/generate', ['month' => $month, 'replace' => true]);
        self::assertSame($result['created'], $again['replaced']);
    }

    public function testRestBetweenShiftsAndUnfilledSlots(): void
    {
        $this->loginAs($this->createCafe());
        $this->api('PUT', '/api/planning/rules', [
            'shifts' => [
                ['label' => 'Ouverture', 'start' => '06:00', 'end' => '14:00', 'kind' => 'morning', 'staff' => [1, 1, 1, 1, 1, 1, 1]],
                ['label' => 'Fermeture', 'start' => '16:00', 'end' => '00:00', 'kind' => 'evening', 'staff' => [1, 1, 1, 1, 1, 1, 1]],
            ],
            'minRestHours' => 11, 'maxWeeklyHours' => 48, 'restDaysPerWeek' => 1,
        ]);
        $this->api('POST', '/api/employees', ['name' => 'Seul']);

        $first = new \DateTimeImmutable('first day of +2 months');
        $result = $this->api('POST', '/api/planning/generate', ['month' => $first->format('Y-m')]);
        // Une seule personne : jamais fermeture puis ouverture le lendemain, un jour de repos par semaine
        self::assertGreaterThan(0, $result['unfilled']);
        self::assertStringContainsString('il manque une personne', $result['warnings'][0]);
        $week = $this->api('GET', '/api/planning?week='.$first->modify('monday this week')->modify('+7 days')->format('Y-m-d'))['shifts'];
        self::assertLessThanOrEqual(6, \count($week));
        $previousEnd = null;
        foreach ($week as $s) {
            $start = new \DateTimeImmutable($s['date'].' '.$s['start']);
            if (null !== $previousEnd) {
                self::assertGreaterThanOrEqual(11 * 3600, $start->getTimestamp() - $previousEnd->getTimestamp());
            }
            $previousEnd = (new \DateTimeImmutable($s['date'].' '.$s['start']))->modify('+'.$s['minutes'].' minutes');
        }
    }

    public function testCurrentMonthKeepsPastDays(): void
    {
        $this->loginAs($this->createCafe());
        $sami = $this->api('POST', '/api/employees', ['name' => 'Sami'])['id'];
        $this->api('POST', '/api/employees', ['name' => 'Leila']);
        $today = new \DateTimeImmutable('today');

        $this->api('POST', '/api/planning/generate', ['month' => $today->modify('first day of last month')->format('Y-m')]);
        self::assertResponseStatusCodeSame(422);

        // Un service passé ce mois-ci (ou hier) reste en place
        $yesterday = $today->modify('-1 day')->format('Y-m-d');
        $this->api('POST', '/api/shifts', ['employeeId' => $sami, 'date' => $yesterday, 'start' => '07:00', 'end' => '15:00']);
        $result = $this->api('POST', '/api/planning/generate', ['month' => $today->format('Y-m'), 'replace' => true]);
        self::assertSame($today->format('Y-m-d'), $result['from']);
        self::assertSame(0, $result['replaced']);
        $shifts = $this->api('GET', '/api/planning?week='.$yesterday)['shifts'];
        self::assertContains($yesterday, array_column($shifts, 'date'));
        self::assertSame([], array_filter($shifts, static fn ($s) => $s['date'] < $yesterday));
    }

    public function testRamadanPeriodUsesItsOwnHoursOnlyBetweenItsDates(): void
    {
        $this->loginAs($this->createCafe());
        $first = new \DateTimeImmutable('first day of +2 months');
        $from = $first->modify('+9 days');
        $to = $first->modify('+15 days');
        $this->api('PUT', '/api/planning/rules', [
            'shifts' => [['label' => 'Journée', 'start' => '08:00', 'end' => '16:00', 'kind' => 'morning', 'staff' => [1, 1, 1, 1, 1, 1, 1]]],
            'minRestHours' => 11, 'maxWeeklyHours' => 48, 'restDaysPerWeek' => 1,
            'periods' => [['label' => 'Ramadan', 'from' => $from->format('Y-m-d'), 'to' => $to->format('Y-m-d'), 'hours' => [['start' => '09:00', 'end' => '15:00']]]],
        ]);
        self::assertResponseIsSuccessful();
        self::assertSame('09:00', $this->api('GET', '/api/planning/rules')['periods'][0]['hours'][0]['start']);
        $this->api('POST', '/api/employees', ['name' => 'Sami']);
        $this->api('POST', '/api/employees', ['name' => 'Nadia']);
        $this->api('POST', '/api/planning/generate', ['month' => $first->format('Y-m')]);
        self::assertResponseStatusCodeSame(201);

        $shifts = [];
        foreach ([$first, $first->modify('+7 days'), $first->modify('+14 days'), $first->modify('+21 days')] as $w) {
            foreach ($this->api('GET', '/api/planning?week='.$w->format('Y-m-d'))['shifts'] as $s) {
                $shifts[$s['date'].$s['employeeId']] = $s;
            }
        }
        $inside = array_filter($shifts, static fn ($s) => $s['date'] >= $from->format('Y-m-d') && $s['date'] <= $to->format('Y-m-d'));
        $outside = array_filter($shifts, static fn ($s) => $s['date'] >= $first->format('Y-m-d') && ($s['date'] < $from->format('Y-m-d') || $s['date'] > $to->format('Y-m-d')));
        self::assertNotEmpty($inside);
        self::assertNotEmpty($outside);
        foreach ($inside as $s) {
            self::assertSame(360, $s['minutes'], 'Ramadan : 6 h');
        }
        foreach ($outside as $s) {
            self::assertSame(480, $s['minutes'], 'Hors Ramadan : 8 h');
        }

        // Dates à l'envers : refusé
        $this->api('PUT', '/api/planning/rules', [
            'shifts' => [['label' => 'Journée', 'start' => '08:00', 'end' => '16:00', 'kind' => 'morning', 'staff' => [1, 1, 1, 1, 1, 1, 1]]],
            'periods' => [['label' => 'Ramadan', 'from' => $to->format('Y-m-d'), 'to' => $from->format('Y-m-d'), 'hours' => [['start' => '09:00', 'end' => '15:00']]]],
        ]);
        self::assertResponseStatusCodeSame(422);
    }
}
