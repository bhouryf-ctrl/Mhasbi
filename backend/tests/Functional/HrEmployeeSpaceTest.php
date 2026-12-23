<?php

namespace App\Tests\Functional;

/** Points importants de l'expert RH : espace salarié, congés (fin de mois, report, ancienneté, solde), heures supplémentaires du planning. */
class HrEmployeeSpaceTest extends ApiTestCase
{
    public function testEmployeeSeesOnlyHisClosedPayslipsAndLeave(): void
    {
        $owner = $this->createCafe('Café Bulletins');
        $this->loginAs($owner);
        $sami = $this->api('POST', '/api/employees', ['name' => 'Sami', 'monthlySalary' => 1_200_000, 'salaryBasis' => 'gross', 'hiredOn' => '2018-03-01'])['id'];
        $other = $this->api('POST', '/api/employees', ['name' => 'Nadia', 'monthlySalary' => 900_000, 'salaryBasis' => 'gross', 'hiredOn' => '2025-01-01'])['id'];
        $password = $this->api('POST', '/api/accounts', ['email' => 'sami.b@example.test', 'name' => 'Sami', 'role' => 'employee', 'employeeId' => $sami])['temporaryPassword'];
        $this->validatePayroll('2026-10');
        $this->api('POST', '/api/payroll/close', ['month' => '2026-10']);
        self::assertResponseStatusCodeSame(201);

        $this->logout();
        $this->useToken($this->api('POST', '/api/login', ['email' => 'sami.b@example.test', 'password' => $password])['token']);
        $this->api('PATCH', '/api/me', ['currentPassword' => $password, 'newPassword' => $password.'-perso']);

        $mine = $this->api('GET', '/api/my-payslips');
        self::assertTrue($mine['linked']);
        self::assertSame(['2026-10'], array_column($mine['payslips'], 'month'));
        self::assertSame(1_200_000, $mine['payslips'][0]['gross']);
        // Plus de 5 ans de service : un jour d'ancienneté en plus
        self::assertSame(1, $mine['leave']['seniority']);
        self::assertSame('Sami', $this->api('GET', '/api/my-payslips/2026-10')['employee']['name']);
        $this->api('GET', '/api/my-payslips/2026-11');
        self::assertResponseStatusCodeSame(404);
        // Jamais la paie des autres
        $this->api('GET', '/api/payroll/'.$other.'/payslip?month=2026-10');
        self::assertResponseStatusCodeSame(403);
        $this->api('GET', '/api/payroll');
        self::assertResponseStatusCodeSame(403);

        // Congé plus long que le solde : alerte « solde insuffisant » pour qui décide
        $leave = $this->api('POST', '/api/staff-requests', ['kind' => 'leave', 'startDate' => '2026-12-01', 'endDate' => '2026-12-31']);
        self::assertResponseStatusCodeSame(201);
        $this->loginAs($owner);
        $seen = array_column($this->api('GET', '/api/staff-requests')['requests'], null, 'id')[$leave['id']];
        self::assertGreaterThan(0, $seen['shortfall']);
        self::assertStringContainsString('Solde de congés insuffisant', $seen['shortfallMessage']);
    }

    public function testOvertimeIsProposedFromThePlanning(): void
    {
        $this->loginAs($this->createCafe());
        $id = $this->api('POST', '/api/employees', ['name' => 'Karim', 'monthlySalary' => 1_000_000, 'salaryBasis' => 'gross', 'hiredOn' => '2025-01-01', 'weeklyHours' => 40])['id'];
        // Semaine du 2 au 7 novembre 2026 : 6 services de 8 h = 48 h pour 40 h au contrat
        foreach (['02', '03', '04', '05', '06', '07'] as $day) {
            $this->api('POST', '/api/shifts', ['employeeId' => $id, 'date' => '2026-11-'.$day, 'start' => '08:00', 'end' => '16:00']);
        }
        $slip = $this->api('GET', '/api/payroll/'.$id.'/payslip?month=2026-11');
        self::assertSame(8 * 60, $slip['overtimeFromPlanning']);
        self::assertSame(0, $slip['extra']['overtimeMinutes']);
    }
}
