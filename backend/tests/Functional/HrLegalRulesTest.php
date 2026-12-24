<?php

namespace App\Tests\Functional;

use App\Service\Payroll\TunisianHolidays;
use App\Service\Payroll\TunisianPayroll;

/** Règles légales demandées par l'expert RH : fériés, clôture, CDD de 4 ans, repos, SIVP/Karama, heures supplémentaires, SMIG 40 h. */
class HrLegalRulesTest extends ApiTestCase
{
    public function testHolidaysAreNotLeaveAndWorkedHolidaysArePaidMore(): void
    {
        self::assertSame('Fête du Travail', TunisianHolidays::name(new \DateTimeImmutable('2026-05-01')));
        self::assertNull(TunisianHolidays::name(new \DateTimeImmutable('2026-05-04')));
        // Semaine du lundi 27 avril au samedi 2 mai 2026 : le 1er mai est férié, il ne compte pas comme jour de congé
        self::assertSame(5, TunisianPayroll::workingDays(new \DateTimeImmutable('2026-04-27'), new \DateTimeImmutable('2026-05-02'), '2026-04', []) + TunisianPayroll::workingDays(new \DateTimeImmutable('2026-04-27'), new \DateTimeImmutable('2026-05-02'), '2026-05', []));

        $this->loginAs($this->createCafe());
        $id = $this->api('POST', '/api/employees', ['name' => 'Sami', 'monthlySalary' => 1_300_000, 'salaryBasis' => 'gross', 'hiredOn' => '2025-01-01'])['id'];
        $this->api('POST', '/api/shifts', ['employeeId' => $id, 'date' => '2026-05-01', 'start' => '08:00', 'end' => '15:00']);
        self::assertResponseStatusCodeSame(201);

        $slip = $this->api('GET', '/api/payroll/'.$id.'/payslip?month=2026-05');
        $lines = array_column($slip['lines'], 'employee', 'code');
        self::assertSame(50_000, $lines['holiday']);
        self::assertStringContainsString('01/05 (Fête du Travail)', implode(' ', $slip['notes']));

        $week = $this->api('GET', '/api/planning?week=2026-04-27');
        self::assertSame([['date' => '2026-05-01', 'name' => 'Fête du Travail']], $week['holidays']);
    }

    public function testClosedMonthFreezesPayslips(): void
    {
        $this->loginAs($this->createCafe());
        $id = $this->api('POST', '/api/employees', ['name' => 'Amira', 'monthlySalary' => 1_000_000, 'salaryBasis' => 'gross', 'hiredOn' => '2025-01-01'])['id'];

        self::assertFalse($this->api('GET', '/api/payroll/close?month=2026-11')['closed']);
        // Sans validation : refusé
        $this->api('POST', '/api/payroll/close', ['month' => '2026-11']);
        self::assertResponseStatusCodeSame(422);
        $this->validatePayroll('2026-11');
        $closed = $this->api('POST', '/api/payroll/close', ['month' => '2026-11']);
        self::assertResponseStatusCodeSame(201);
        self::assertCount(1, $closed['closed']);
        $net = $closed['closed'][0]['net'];
        self::assertTrue($this->api('GET', '/api/payroll/close?month=2026-11')['closed']);
        self::assertTrue($this->api('GET', '/api/payroll?month=2026-11')['closed']);

        // La fiche change ensuite : le bulletin remis reste le même
        $this->api('PUT', '/api/employees/'.$id, ['name' => 'Amira', 'monthlySalary' => 2_000_000, 'salaryBasis' => 'gross', 'hiredOn' => '2025-01-01']);
        $slip = $this->api('GET', '/api/payroll/'.$id.'/payslip?month=2026-11');
        self::assertSame($net, $slip['slip']['net']);
        self::assertNotNull($slip['closed']);
        self::assertNull($this->api('GET', '/api/payroll/'.$id.'/payslip?month=2026-12')['closed']);

        // Plus aucune modification possible pour ce mois
        $this->api('PUT', '/api/payroll/'.$id.'/extras', ['month' => '2026-11', 'overtimeHours' => 4, 'bonus' => 0]);
        self::assertResponseStatusCodeSame(422);
        $this->api('POST', '/api/payroll/compute', ['month' => '2026-11']);
        self::assertResponseStatusCodeSame(422);
        $this->api('POST', '/api/payroll/close', ['month' => '2026-11']);
        self::assertResponseStatusCodeSame(422);
        $this->api('POST', '/api/payroll/close', ['month' => '2099-01']);
        self::assertResponseStatusCodeSame(422);
    }

    public function testFixedTermContractCannotExceedFourYears(): void
    {
        $this->loginAs($this->createCafe());
        $id = $this->api('POST', '/api/employees', ['name' => 'Karim', 'monthlySalary' => 900_000, 'hiredOn' => '2023-03-01'])['id'];

        $refused = $this->api('PUT', '/api/payroll/'.$id.'/details', ['contractType' => 'cdd', 'contractEnd' => '2027-06-30']);
        self::assertResponseStatusCodeSame(422);
        self::assertStringContainsString('passez Karim en CDI', json_encode($refused, \JSON_UNESCAPED_UNICODE));

        $this->api('PUT', '/api/payroll/'.$id.'/details', ['contractType' => 'cdd', 'contractEnd' => '2027-02-15']);
        self::assertResponseIsSuccessful();
        $hr = $this->api('GET', '/api/payroll/'.$id.'/hr');
        self::assertSame(['2027-02-28', true], [$hr['employee']['cddLimit'], $hr['employee']['cdiRequired']]);
        // Une prolongation de 6 mois dépasserait les 4 ans
        $this->api('POST', '/api/payroll/'.$id.'/extend', ['months' => 6]);
        self::assertResponseStatusCodeSame(422);

        $this->api('POST', '/api/payroll/'.$id.'/to-cdi');
        self::assertResponseIsSuccessful();
        $hr = $this->api('GET', '/api/payroll/'.$id.'/hr');
        self::assertSame(['cdi', null, false], [$hr['employee']['contractType'], $hr['employee']['contractEnd'], $hr['employee']['cdiRequired']]);
    }

    public function testWeeklyRestIsMandatory(): void
    {
        $this->loginAs($this->createCafe());
        $id = $this->api('POST', '/api/employees', ['name' => 'Youssef'])['id'];
        foreach (['2026-12-07', '2026-12-08', '2026-12-09', '2026-12-10', '2026-12-11', '2026-12-12'] as $day) {
            $this->api('POST', '/api/shifts', ['employeeId' => $id, 'date' => $day, 'start' => '08:00', 'end' => '12:00']);
            self::assertResponseStatusCodeSame(201);
        }
        $refused = $this->api('POST', '/api/shifts', ['employeeId' => $id, 'date' => '2026-12-13', 'start' => '08:00', 'end' => '12:00']);
        self::assertResponseStatusCodeSame(422);
        self::assertStringContainsString('jour de repos par semaine est obligatoire', json_encode($refused, \JSON_UNESCAPED_UNICODE));
        // Un autre service le même jour reste possible
        $this->api('POST', '/api/shifts', ['employeeId' => $id, 'date' => '2026-12-12', 'start' => '18:00', 'end' => '22:00']);
        self::assertResponseStatusCodeSame(201);

        $rules = $this->api('GET', '/api/planning/rules');
        $rules['restDaysPerWeek'] = 0;
        $this->api('PUT', '/api/planning/rules', $rules);
        self::assertResponseStatusCodeSame(422);
    }

    public function testInternshipKaramaAndOvertimeRules(): void
    {
        $this->loginAs($this->createCafe());
        // SIVP : indemnité de stage, sans CNSS ni impôt
        $sivp = $this->api('POST', '/api/employees', ['name' => 'Ines', 'monthlySalary' => 400_000, 'salaryBasis' => 'gross', 'hiredOn' => '2026-01-01'])['id'];
        $this->api('PUT', '/api/payroll/'.$sivp.'/details', ['contractType' => 'sivp', 'contractEnd' => '2026-12-31']);
        $slip = $this->api('GET', '/api/payroll/'.$sivp.'/payslip?month=2026-10')['slip'];
        self::assertSame([0, 0, 0, 400_000, 400_000], [$slip['cnss'], $slip['irpp'], $slip['cnssEmployer'], $slip['net'], $slip['employerCost']]);

        // Karama : le salarié cotise, la part patronale CNSS est prise en charge
        $karama = $this->api('POST', '/api/employees', ['name' => 'Walid', 'monthlySalary' => 1_000_000, 'salaryBasis' => 'gross', 'hiredOn' => '2026-01-01'])['id'];
        $this->api('PUT', '/api/payroll/'.$karama.'/details', ['contractType' => 'karama', 'contractEnd' => '2026-12-31']);
        $slip = $this->api('GET', '/api/payroll/'.$karama.'/payslip?month=2026-10')['slip'];
        self::assertSame([91_800, 0], [$slip['cnss'], $slip['cnssEmployer']]);

        // Contrat de 40 h : heures jusqu'à 48 h majorées de 25 %, au-delà de 75 %
        $part = $this->api('POST', '/api/employees', ['name' => 'Nour', 'monthlySalary' => 1_040_000, 'salaryBasis' => 'gross', 'hiredOn' => '2026-01-01', 'weeklyHours' => 40])['id'];
        $this->api('PUT', '/api/payroll/'.$part.'/extras', ['month' => '2026-10', 'overtimeHours' => 40, 'bonus' => 0]);
        $lines = array_column($this->api('GET', '/api/payroll/'.$part.'/payslip?month=2026-10')['lines'], null, 'code');
        // 8 h × 52 / 12 = 34 h 40 à 25 %, le reste (5 h 20) à 75 %
        self::assertSame([2080, 320], [$lines['overtime']['base'], $lines['overtime_75']['base']]);
        self::assertStringContainsString('25 %', $lines['overtime']['label']);
        self::assertStringContainsString('75 %', $lines['overtime_75']['label']);

        // SMIG : régime 40 h distinct, au prorata entre 40 et 48 h
        self::assertSame([471_920, 554_736, 513_328, 235_960], [TunisianPayroll::smig('2026-05', 40), TunisianPayroll::smig('2026-05', 48), TunisianPayroll::smig('2026-05', 44), TunisianPayroll::smig('2026-05', 20)]);
    }

    public function testOvertimeCountsTheWholeWeekWithClockedHoursAndWeeklyThresholds(): void
    {
        $this->loginAs($this->createCafe());
        $id = $this->api('POST', '/api/employees', ['name' => 'Karim', 'monthlySalary' => 1_040_000, 'salaryBasis' => 'gross', 'hiredOn' => '2025-01-01', 'weeklyHours' => 40])['id'];
        // Semaine du lundi 28 septembre au dimanche 4 octobre 2026 : 6 services de 9 h 20 = 56 h, à cheval sur deux mois
        foreach (['2026-09-28', '2026-09-29', '2026-09-30', '2026-10-01', '2026-10-02', '2026-10-03'] as $day) {
            $this->api('POST', '/api/shifts', ['employeeId' => $id, 'date' => $day, 'start' => '08:00', 'end' => '17:20']);
            self::assertResponseStatusCodeSame(201);
        }
        // La semaine finit en octobre : ses 16 h en plus vont sur octobre, rien sur septembre
        self::assertSame(0, $this->api('GET', '/api/payroll/'.$id.'/payslip?month=2026-09')['overtimeFromPlanning']);
        self::assertSame(16 * 60, $this->api('GET', '/api/payroll/'.$id.'/payslip?month=2026-10')['overtimeFromPlanning']);
        // Seuils de la semaine : 8 h à 25 % (jusqu'à 48 h), 8 h à 75 % (au-delà), pas 16 h à 25 %
        $this->api('PUT', '/api/payroll/'.$id.'/extras', ['month' => '2026-10', 'overtimeHours' => 16, 'bonus' => 0]);
        $lines = array_column($this->api('GET', '/api/payroll/'.$id.'/payslip?month=2026-10')['lines'], null, 'code');
        self::assertSame([480, 480], [$lines['overtime']['base'], $lines['overtime_75']['base']]);
    }

    public function testAdvanceCannotExceedThePayslipNet(): void
    {
        $owner = $this->createCafe('Café Net');
        $this->loginAs($owner);
        $id = $this->api('POST', '/api/employees', ['name' => 'Sami', 'monthlySalary' => 1_000_000, 'salaryBasis' => 'gross', 'hiredOn' => '2024-01-01'])['id'];
        $password = $this->api('POST', '/api/accounts', ['email' => 'sami.net@example.test', 'name' => 'Sami', 'role' => 'employee', 'employeeId' => $id])['temporaryPassword'];
        $net = $this->api('GET', '/api/payroll/'.$id.'/payslip?month='.(new \DateTimeImmutable('today'))->format('Y-m'))['slip']['net'];
        self::assertLessThan(1_000_000, $net);

        $this->logout();
        $this->useToken($this->api('POST', '/api/login', ['email' => 'sami.net@example.test', 'password' => $password])['token']);
        $this->api('PATCH', '/api/me', ['currentPassword' => $password, 'newPassword' => $password.'-perso']);
        // 999 DT demandés pour un brut de 1 000 DT : plus que le net du bulletin, refusé
        $this->api('POST', '/api/staff-requests', ['kind' => 'advance', 'amount' => 999]);
        self::assertResponseStatusCodeSame(422);
        $this->api('POST', '/api/staff-requests', ['kind' => 'advance', 'amount' => 100]);
        self::assertResponseStatusCodeSame(201);
    }
}
