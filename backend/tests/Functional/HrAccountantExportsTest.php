<?php

namespace App\Tests\Functional;

/** Autres recommandations de l'expert RH : exports CNSS et IRPP, barème de la convention, « Mon équipe » du gérant. */
class HrAccountantExportsTest extends ApiTestCase
{
    public function testCnssAndIrppExportsFollowTheClosedPayslips(): void
    {
        $this->loginAs($this->createCafe('Café Export'));
        $sami = $this->api('POST', '/api/employees', ['name' => 'Sami', 'monthlySalary' => 1_000_000, 'salaryBasis' => 'gross', 'hiredOn' => '2025-01-01'])['id'];
        $this->api('PUT', '/api/employees/'.$sami, ['name' => 'Sami', 'monthlySalary' => 1_000_000, 'salaryBasis' => 'gross', 'hiredOn' => '2025-01-01', 'cnssNumber' => '11112222-03']);
        $stagiaire = $this->api('POST', '/api/employees', ['name' => 'Yasmine', 'monthlySalary' => 300_000, 'salaryBasis' => 'gross', 'hiredOn' => '2025-01-01'])['id'];
        $this->api('PUT', '/api/payroll/'.$stagiaire.'/details', ['contractType' => 'sivp', 'contractEnd' => '2027-06-30']);
        foreach (['2026-07', '2026-08', '2026-09'] as $month) {
            $this->validatePayroll($month);
            $this->api('POST', '/api/payroll/close', ['month' => $month]);
            self::assertResponseStatusCodeSame(201);
        }

        // La paie clôturée entre dans la comptabilité générale : une écriture équilibrée par mois
        $ledger = $this->api('GET', '/api/accounting/ledger?from=2026-07&to=2026-09');
        $payroll = array_values(array_filter($ledger['entries'], static fn (array $e) => 'PA' === $e['journal']));
        self::assertCount(3, $payroll);
        self::assertSame(array_sum(array_column($payroll[0]['lines'], 'debit')), array_sum(array_column($payroll[0]['lines'], 'credit')));
        $balance = array_column($ledger['balance'], 'balance', 'account');
        self::assertSame(3 * 1_300_000, $balance['640']);
        self::assertLessThan(0, $balance['453'], 'Cotisations CNSS dues : solde créditeur.');
        self::assertSame($ledger['statements']['balanceSheet']['totalAssets'], $ledger['statements']['balanceSheet']['totalLiabilities']);

        $cnss = $this->api('GET', '/api/payroll/declarations/cnss?year=2026&quarter=3');
        self::assertTrue($cnss['final']);
        // Le stagiaire SIVP n'est pas déclaré
        self::assertSame(['Sami'], array_column($cnss['rows'], 'name'));
        self::assertSame([1_000_000, 1_000_000, 1_000_000], $cnss['rows'][0]['gross']);
        self::assertSame(3 * 91_800, $cnss['rows'][0]['employee']);
        self::assertSame(3 * 165_700, $cnss['rows'][0]['employer']);

        $this->rawGet('/api/payroll/declarations/cnss?year=2026&quarter=3&format=html');
        self::assertResponseIsSuccessful();
        self::assertStringContainsString('3e trimestre 2026', (string) $this->client->getResponse()->getContent());
        $this->rawGet('/api/payroll/declarations/cnss?year=2026&quarter=3&format=csv');
        self::assertStringContainsString('11112222-03', (string) $this->client->getResponse()->getContent());
        $this->api('GET', '/api/payroll/declarations/cnss?year=2026&quarter=5');
        self::assertResponseStatusCodeSame(422);

        $irpp = $this->api('GET', '/api/payroll/declarations/irpp?year=2026');
        $july = array_column($irpp['months'], null, 'month')['2026-07'];
        $slip = $this->api('GET', '/api/payroll/'.$sami.'/payslip?month=2026-07')['slip'];
        self::assertTrue($july['closed']);
        self::assertSame($slip['irpp'], $july['irpp']);
        self::assertSame($slip['css'], $july['css']);
        self::assertFalse($irpp['final']);
        self::assertSame(['Sami', 'Yasmine'], array_column($irpp['people'], 'name'));

        // Certificat de retenue de l'année pour le salarié, à imprimer
        $this->rawGet('/api/payroll/'.$sami.'/withholding-certificate?year=2026');
        self::assertResponseIsSuccessful();
        $html = (string) $this->client->getResponse()->getContent();
        self::assertStringContainsString('Certificat de retenue', $html);
        self::assertStringContainsString('Sami', $html);
        $this->rawGet('/api/payroll/'.$sami.'/withholding-certificate?year=2020');
        self::assertResponseStatusCodeSame(422);
    }

    public function testSalaryGridWarnsAndFillsTheBonuses(): void
    {
        $this->loginAs($this->createCafe());
        $id = $this->api('POST', '/api/employees', ['name' => 'Karim', 'monthlySalary' => 600_000, 'salaryBasis' => 'gross', 'hiredOn' => '2025-01-01'])['id'];

        $this->api('PUT', '/api/payroll/salary-grid', ['grid' => [['code' => '4', 'label' => 'Serveur', 'minGross' => '650,000', 'transportAllowance' => '36,112', 'attendanceBonus' => 20]]]);
        self::assertResponseIsSuccessful();
        $this->api('PUT', '/api/payroll/salary-grid', ['grid' => [['code' => '4', 'minGross' => 0]]]);
        self::assertResponseStatusCodeSame(422);
        self::assertSame(650_000, $this->api('GET', '/api/payroll/salary-grid')['grid'][0]['minGross']);

        $saved = $this->api('PUT', '/api/payroll/'.$id.'/details', ['category' => '4', 'contractType' => 'cdi', 'applyGrid' => true]);
        self::assertStringContainsString('sous le barème', $saved['warnings'][0]);
        $hr = $this->api('GET', '/api/payroll/'.$id.'/hr');
        self::assertSame([36_112, 20_000], [$hr['employee']['transportAllowance'], $hr['employee']['attendanceBonus']]);
        self::assertNotNull($hr['gridWarning']);
        $slip = $this->api('GET', '/api/payroll/'.$id.'/payslip?month=2026-11');
        self::assertStringContainsString('sous le barème', implode(' ', $slip['notes']));
    }

    public function testManagerSeesTeamWithoutSalaries(): void
    {
        $owner = $this->createCafe('Café Équipe');
        $this->loginAs($owner);
        $this->api('POST', '/api/employees', ['name' => 'Amel', 'monthlySalary' => 987_654, 'hiredOn' => '2025-01-01']);
        $nadia = $this->api('POST', '/api/employees', ['name' => 'Nadia'])['id'];
        $password = $this->api('POST', '/api/accounts', ['email' => 'nadia.g@example.test', 'name' => 'Nadia', 'role' => 'manager', 'employeeId' => $nadia])['temporaryPassword'];

        $this->logout();
        $this->useToken($this->api('POST', '/api/login', ['email' => 'nadia.g@example.test', 'password' => $password])['token']);
        $this->api('PATCH', '/api/me', ['currentPassword' => $password, 'newPassword' => $password.'-perso']);
        $team = $this->api('GET', '/api/team-hr');
        self::assertResponseIsSuccessful();
        self::assertSame(['Amel', 'Nadia'], array_column($team['employees'], 'name'));
        self::assertStringNotContainsString('987', json_encode($team));
        self::assertArrayHasKey('remaining', $team['employees'][0]['leave']);
        $this->api('GET', '/api/payroll/declarations/cnss');
        self::assertResponseStatusCodeSame(403);
    }
}
