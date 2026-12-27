<?php

namespace App\Tests\Functional;

use App\Service\Reservations\Reservations;

/** Avances demandées par l'employé, pointage (retards, heures en plus), pourboires partagés. */
class HrDailyToolsTest extends ApiTestCase
{
    /** @return array{0: int, 1: string} fiche et mot de passe d'un employé lié à un compte */
    private function employee(string $name, string $email, ?int $salary = 1_000_000): array
    {
        $id = $this->api('POST', '/api/employees', ['name' => $name, 'monthlySalary' => $salary, 'salaryBasis' => 'net', 'hiredOn' => '2024-01-01'])['id'];
        $password = $this->api('POST', '/api/accounts', ['email' => $email, 'name' => $name, 'role' => 'employee', 'employeeId' => $id])['temporaryPassword'];

        return [$id, $password];
    }

    private function loginEmployee(string $email, string $password): void
    {
        $this->logout();
        $this->useToken($this->api('POST', '/api/login', ['email' => $email, 'password' => $password])['token']);
        $this->api('PATCH', '/api/me', ['currentPassword' => $password, 'newPassword' => $password.'-perso']);
    }

    public function testEmployeeAsksForAnAdvanceAndOwnerPaysIt(): void
    {
        $owner = $this->createCafe('Café Avance');
        $this->loginAs($owner);
        [$sami, $password] = $this->employee('Sami', 'sami.av@example.test');

        $this->loginEmployee('sami.av@example.test', $password);
        $this->api('POST', '/api/staff-requests', ['kind' => 'advance', 'amount' => 1500]);
        self::assertResponseStatusCodeSame(422);
        $request = $this->api('POST', '/api/staff-requests', ['kind' => 'advance', 'amount' => 150, 'note' => 'Loyer']);
        self::assertResponseStatusCodeSame(201);
        self::assertSame(['advance', 150_000, false], [$request['kind'], $request['amount'], $request['paid']]);
        $this->api('POST', '/api/staff-requests', ['kind' => 'advance', 'amount' => 50]);
        self::assertResponseStatusCodeSame(422);

        // Le propriétaire accepte : l'avance est versée (sortie d'argent « Salaires ») et retirée du reste à payer
        $this->logout();
        $this->loginAs($owner);
        $done = $this->api('PUT', '/api/staff-requests/'.$request['id'].'/decision', ['status' => 'approved', 'paymentMethod' => 'cash']);
        self::assertSame(['approved', true], [$done['status'], $done['paid']]);
        $month = (new \DateTimeImmutable('today'))->format('Y-m');
        $row = array_values(array_filter($this->api('GET', '/api/payroll?month='.$month)['employees'], static fn ($r) => $r['employeeId'] === $sami))[0] ?? null;
        self::assertNotNull($row);
        self::assertSame([150_000, 850_000], [$row['advances'], $row['remaining']]);
        $slip = $this->api('GET', '/api/payroll/'.$sami.'/payslip?month='.$month);
        self::assertSame(150_000, $slip['advances']);
        self::assertSame(max(0, (int) $slip['slip']['net'] - 150_000), $slip['netToPay']);
        // La date de paiement est une mention obligatoire du bulletin
        self::assertSame([['advance', 150_000]], array_map(static fn (array $p) => [$p['kind'], $p['amount']], $slip['payments']));
        $this->rawGet('/api/payroll/'.$sami.'/payslip?month='.$month.'&format=html');
        self::assertStringContainsString((new \DateTimeImmutable($slip['payments'][0]['paidOn']))->format('d/m/Y').' (avance)', (string) $this->client->getResponse()->getContent());

        // Revenir sur la réponse annule le versement
        $this->api('PUT', '/api/staff-requests/'.$request['id'].'/reopen');
        $row = array_values(array_filter($this->api('GET', '/api/payroll?month='.$month)['employees'], static fn ($r) => $r['employeeId'] === $sami))[0];
        self::assertSame(0, $row['advances']);
    }

    public function testClockInOutLatenessAndCorrection(): void
    {
        $owner = $this->createCafe('Café Pointage');
        $this->loginAs($owner);
        [$sami, $password] = $this->employee('Sami', 'sami.pt@example.test');
        $now = Reservations::now();
        $start = $now->modify('-20 minutes');
        $shift = $this->api('POST', '/api/shifts', ['employeeId' => $sami, 'date' => $start->format('Y-m-d'), 'start' => $start->format('H:i'), 'end' => $start->modify('+4 hours')->format('H:i')]);
        self::assertResponseStatusCodeSame(201);

        $this->loginEmployee('sami.pt@example.test', $password);
        self::assertSame('in', $this->api('GET', '/api/my-planning')['clock']['action']);
        $this->api('POST', '/api/my-planning/clock', ['action' => 'out']);
        self::assertResponseStatusCodeSame(422);
        $in = $this->api('POST', '/api/my-planning/clock', ['action' => 'in']);
        self::assertSame('late', $in['attendance']);
        self::assertGreaterThanOrEqual(19, $in['lateMinutes']);
        self::assertStringContainsString('min de retard', $in['message']);
        self::assertSame('out', $this->api('GET', '/api/my-planning')['clock']['action']);
        $out = $this->api('POST', '/api/my-planning/clock', ['action' => 'out']);
        self::assertGreaterThan(200, $out['earlyMinutes']);
        // L'employé ne voit pas le rapport de l'équipe
        $this->api('GET', '/api/attendance');
        self::assertResponseStatusCodeSame(403);

        $this->logout();
        $this->loginAs($owner);
        $report = $this->api('GET', '/api/attendance?from='.$start->format('Y-m-d').'&to='.$start->format('Y-m-d'));
        self::assertSame(1, $report['people'][0]['lates']);
        self::assertContains('late', array_column($report['incidents'], 'kind'));
        self::assertContains('early', array_column($report['incidents'], 'kind'));

        // Le gérant corrige : arrivé à l'heure, parti 45 min après la fin
        $fixed = $this->api('PUT', '/api/shifts/'.$shift['id'].'/clock', ['in' => $start->format('H:i'), 'out' => $start->modify('+4 hours 45 minutes')->format('H:i')]);
        self::assertSame(['present', 0, 45], [$fixed['attendance'], $fixed['lateMinutes'], $fixed['extraMinutes']]);
        $report = $this->api('GET', '/api/attendance?from='.$start->format('Y-m-d').'&to='.$start->format('Y-m-d'));
        self::assertSame([0, 45], [$report['people'][0]['lates'], $report['people'][0]['extraMinutes']]);
    }

    public function testClockIsCheckedByCodeOrPosition(): void
    {
        $owner = $this->createCafe('Café Contrôle');
        $this->loginAs($owner);
        [$sami, $password] = $this->employee('Sami', 'sami.ctl@example.test');
        $now = Reservations::now();
        $start = $now->modify('-5 minutes');
        $this->api('POST', '/api/shifts', ['employeeId' => $sami, 'date' => $start->format('Y-m-d'), 'start' => $start->format('H:i'), 'end' => $start->modify('+4 hours')->format('H:i')]);
        self::assertResponseStatusCodeSame(201);

        // Position sans emplacement du café : refusé ; avec l'emplacement : accepté
        $this->api('PUT', '/api/attendance/settings', ['check' => 'position']);
        self::assertResponseStatusCodeSame(422);
        $this->api('PUT', '/api/tables', ['location' => ['latitude' => 36.8065, 'longitude' => 10.1815]]);
        self::assertSame(['any', true], array_values(array_intersect_key($this->api('PUT', '/api/attendance/settings', ['check' => 'any']), array_flip(['check', 'hasLocation']))));
        $code = $this->api('GET', '/api/attendance/code');
        self::assertMatchesRegularExpression('/^\d{6}$/', $code['code']);

        $this->loginEmployee('sami.ctl@example.test', $password);
        self::assertSame('any', $this->api('GET', '/api/my-planning')['clockCheck']);
        // Sans preuve, avec un faux code, ou loin du café (environ 3 km) : refusé
        foreach ([[], ['code' => '000000' === $code['code'] ? '111111' : '000000'], ['latitude' => 36.8335, 'longitude' => 10.1815, 'accuracy' => 20]] as $proof) {
            $refused = $this->api('POST', '/api/my-planning/clock', ['action' => 'in'] + $proof);
            self::assertResponseStatusCodeSame(422);
        }
        self::assertStringContainsString('km de l\'établissement', json_encode($refused, \JSON_UNESCAPED_UNICODE));
        // Sur place (environ 60 m) : accepté ; départ avec le code affiché
        $in = $this->api('POST', '/api/my-planning/clock', ['action' => 'in', 'latitude' => 36.8070, 'longitude' => 10.1818, 'accuracy' => 15]);
        self::assertSame('position', $in['clockInProof']);
        $out = $this->api('POST', '/api/my-planning/clock', ['action' => 'out', 'code' => $code['code']]);
        self::assertSame(['position', 'code'], [$out['clockInProof'], $out['clockOutProof']]);

        // Seul le propriétaire change le réglage ; l'employé ne voit pas le code
        $this->api('PUT', '/api/attendance/settings', ['check' => 'none']);
        self::assertResponseStatusCodeSame(403);
        $this->api('GET', '/api/attendance/code');
        self::assertResponseStatusCodeSame(403);
    }

    public function testTipsAreSharedByHoursAndEachSeesTheirShare(): void
    {
        $owner = $this->createCafe('Café Pourboire');
        $this->loginAs($owner);
        [$sami, $password] = $this->employee('Sami', 'sami.tip@example.test');
        [$nadia] = $this->employee('Nadia', 'nadia.tip@example.test');
        [$ali] = $this->employee('Ali', 'ali.tip@example.test');
        $day = (new \DateTimeImmutable('yesterday'))->format('Y-m-d');
        $this->api('POST', '/api/shifts', ['employeeId' => $sami, 'date' => $day, 'start' => '08:00', 'end' => '16:00']);
        $this->api('POST', '/api/shifts', ['employeeId' => $nadia, 'date' => $day, 'start' => '12:00', 'end' => '16:00']);
        $absent = $this->api('POST', '/api/shifts', ['employeeId' => $ali, 'date' => $day, 'start' => '16:00', 'end' => '23:00']);
        $this->api('PUT', '/api/shifts/'.$absent['id'].'/attendance', ['status' => 'absent']);

        // 8 h et 4 h : 2/3 et 1/3 ; l'absent n'a rien
        $preview = $this->api('GET', '/api/tips/preview?date='.$day.'&amount=90&method=hours');
        self::assertSame(['Sami' => 60_000, 'Nadia' => 30_000], array_column($preview['shares'], 'amount', 'name'));
        $pool = $this->api('POST', '/api/tips', ['date' => $day, 'amount' => 100, 'method' => 'equal', 'note' => 'Soirée']);
        self::assertResponseStatusCodeSame(201);
        self::assertSame(100_000, array_sum(array_column($pool['shares'], 'amount')));
        self::assertSame(['Sami' => 50_000, 'Nadia' => 50_000], array_column($pool['shares'], 'amount', 'name'));
        // Arrondi : le reste va à la plus grosse part
        $odd = $this->api('POST', '/api/tips', ['date' => $day, 'amount' => 10, 'method' => 'hours']);
        self::assertSame(['Sami' => 6_700, 'Nadia' => 3_300], array_column($odd['shares'], 'amount', 'name'));
        // Personnes choisies à la main
        $chosen = $this->api('POST', '/api/tips', ['date' => $day, 'amount' => 20, 'method' => 'equal', 'employeeIds' => [$ali, $nadia]]);
        self::assertEquals(['Ali' => 10_000, 'Nadia' => 10_000], array_column($chosen['shares'], 'amount', 'name'));
        $this->api('POST', '/api/tips', ['date' => (new \DateTimeImmutable('tomorrow'))->format('Y-m-d'), 'amount' => 20]);
        self::assertResponseStatusCodeSame(422);

        $month = substr($day, 0, 7);
        $list = $this->api('GET', '/api/tips?month='.$month);
        self::assertSame(130_000, $list['total']);
        self::assertSame(56_700, array_column($list['people'], 'amount', 'name')['Sami']);

        $this->loginEmployee('sami.tip@example.test', $password);
        $mine = $this->api('GET', '/api/my-tips?month='.$month);
        self::assertSame([56_700, 2], [$mine['total'], \count($mine['lines'])]);
        $this->api('GET', '/api/tips');
        self::assertResponseStatusCodeSame(403);
    }

    public function testDailyPaidWaiterIsPaidForTheDaysWorked(): void
    {
        $owner = $this->createCafe('Café Journée');
        $this->loginAs($owner);
        $id = $this->api('POST', '/api/employees', ['name' => 'Walid', 'role' => 'Serveur', 'salaryBasis' => 'net', 'dailyRate' => 30_000, 'hiredOn' => '2024-01-01'])['id'];
        self::assertResponseStatusCodeSame(201);
        $e = array_values(array_filter($this->api('GET', '/api/employees'), static fn ($x) => $x['id'] === $id))[0];
        self::assertSame([30_000, 780_000], [$e['dailyRate'], $e['monthlySalary']]);

        // Le mois dernier : 3 jours au planning, dont 1 absence
        $month = (new \DateTimeImmutable('first day of last month'))->format('Y-m');
        $shifts = [];
        foreach (['05', '06', '07'] as $d) {
            $shifts[] = $this->api('POST', '/api/shifts', ['employeeId' => $id, 'date' => $month.'-'.$d, 'start' => '08:00', 'end' => '16:00'])['id'];
        }
        $this->api('PUT', '/api/shifts/'.$shifts[2].'/attendance', ['status' => 'absent']);
        $row = array_values(array_filter($this->api('GET', '/api/payroll?month='.$month)['employees'], static fn ($r) => $r['employeeId'] === $id))[0];
        self::assertSame(2, $row['workedDays']);
        // 2 jours × 30 DT net
        self::assertEqualsWithDelta(60_000, $row['salary'], 1_000);
        $slip = $this->api('GET', '/api/payroll/'.$id.'/payslip?month='.$month);
        self::assertEqualsWithDelta(60_000, $slip['slip']['net'], 1_000);

        // Mois sans aucun jour au planning : rien à payer
        $empty = (new \DateTimeImmutable('first day of -3 months'))->format('Y-m');
        $row = array_values(array_filter($this->api('GET', '/api/payroll?month='.$empty)['employees'], static fn ($r) => $r['employeeId'] === $id))[0];
        self::assertSame([0, 0], [$row['workedDays'], $row['salary']]);

        // Avance : pas plus que ce qui est gagné à ce jour ce mois-ci
        $this->api('PUT', '/api/employees/'.$id, ['name' => 'Walid', 'salaryBasis' => 'net', 'dailyRate' => 30_000]);
        self::assertResponseIsSuccessful();
        $today = (new \DateTimeImmutable('today'))->format('Y-m-d');
        $this->api('POST', '/api/shifts', ['employeeId' => $id, 'date' => $today, 'start' => '00:00', 'end' => '06:00']);
        $this->api('POST', '/api/salary-payments', ['employeeId' => $id, 'month' => substr($today, 0, 7), 'kind' => 'advance', 'amount' => 40_000]);
        self::assertResponseStatusCodeSame(422);
        $this->api('POST', '/api/salary-payments', ['employeeId' => $id, 'month' => substr($today, 0, 7), 'kind' => 'advance', 'amount' => 30_000]);
        self::assertResponseIsSuccessful();
    }

    public function testWeeklyPaidWaiterGetsEachWeekMinusAdvances(): void
    {
        $this->loginAs($this->createCafe());
        $id = $this->api('POST', '/api/employees', ['name' => 'Hamza', 'role' => 'Chicha', 'dailyRate' => 35_000, 'payFrequency' => 'week'])['id'];
        self::assertSame('week', $this->api('GET', '/api/employees')[0]['payFrequency'] ?? null);
        $month = (new \DateTimeImmutable('first day of last month'))->format('Y-m');
        // Une semaine entière du mois (celle du 8) : 3 jours au planning
        $monday = (new \DateTimeImmutable($month.'-08'))->modify('monday this week');
        foreach ([0, 1, 2] as $d) {
            $this->api('POST', '/api/shifts', ['employeeId' => $id, 'date' => $monday->modify("+$d days")->format('Y-m-d'), 'start' => '08:00', 'end' => '16:00']);
            self::assertResponseIsSuccessful();
        }
        $this->api('POST', '/api/salary-payments', ['employeeId' => $id, 'month' => $month, 'kind' => 'advance', 'amount' => 20_000, 'paymentMethod' => 'cash']);
        self::assertResponseIsSuccessful();

        $pick = static fn (array $r) => array_values(array_filter($r['weeks'], static fn ($w) => $w['start'] === $monday->format('Y-m-d')))[0];
        $week = $pick($this->api('GET', "/api/payroll/$id/weeks?month=$month"));
        self::assertSame([3, 105_000, 20_000, 85_000], [$week['workedDays'], $week['earned'], $week['advanceDeducted'], $week['due']]);

        $this->api('POST', '/api/salary-payments', ['employeeId' => $id, 'month' => $month, 'kind' => 'week', 'weekStart' => $week['start'], 'paymentMethod' => 'cash']);
        self::assertResponseIsSuccessful();
        self::assertSame(0, $pick($this->api('GET', "/api/payroll/$id/weeks?month=$month"))['due']);
        // Payer deux fois la même semaine : refusé
        $this->api('POST', '/api/salary-payments', ['employeeId' => $id, 'month' => $month, 'kind' => 'week', 'weekStart' => $week['start'], 'paymentMethod' => 'cash']);
        self::assertResponseStatusCodeSame(422);
    }
}
