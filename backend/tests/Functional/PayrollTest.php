<?php

namespace App\Tests\Functional;

final class PayrollTest extends ApiTestCase
{
    public function testMonthlySalaryAdvancesAndBalance(): void
    {
        $this->loginAs($this->createCafe());
        $sami = $this->api('POST', '/api/employees', ['name' => 'Sami', 'monthlySalary' => 900_000, 'hiredOn' => '2025-03-01'])['id'];
        self::assertSame(900_000, $this->api('GET', '/api/employees')[0]['monthlySalary']);
        $this->api('POST', '/api/shifts', ['employeeId' => $sami, 'date' => '2026-11-30', 'start' => '07:00', 'end' => '15:00']);
        $this->api('POST', '/api/shifts', ['employeeId' => $sami, 'date' => '2026-12-01', 'start' => '07:00', 'end' => '15:00']);

        // Le salaire convenu est proposé, à confirmer
        $month = $this->api('GET', '/api/payroll?month=2026-12');
        $row = $month['employees'][0];
        self::assertSame([900_000, false, 900_000, 480], [$row['salary'], $row['confirmed'], $row['remaining'], $row['plannedMinutes']]);
        self::assertSame(1, $month['toConfirm']);

        // Deux avances dans le mois, en espèces
        $advance = $this->api('POST', '/api/salary-payments', ['employeeId' => $sami, 'kind' => 'advance', 'amount' => 150_000, 'date' => '2026-12-05', 'paymentMethod' => 'cash']);
        self::assertResponseStatusCodeSame(201);
        self::assertSame(['2026-12', 'Avance'], [$advance['month'], $advance['kindLabel']]);
        $this->api('POST', '/api/salary-payments', ['employeeId' => $sami, 'kind' => 'advance', 'amount' => 100_000, 'date' => '2026-12-15']);

        // Ce mois-ci : heures en plus, 950 DT
        $row = $this->api('PUT', '/api/payroll/'.$sami, ['month' => '2026-12', 'salary' => 950_000, 'note' => 'Heures en plus du match']);
        self::assertSame([950_000, true, 250_000, 700_000], [$row['salary'], $row['confirmed'], $row['advances'], $row['remaining']]);
        $this->api('PUT', '/api/payroll/'.$sami, ['month' => '2026-12', 'salary' => 200_000]);
        self::assertResponseStatusCodeSame(422);

        // Une avance ne peut pas dépasser le reste
        $result = $this->api('POST', '/api/salary-payments', ['employeeId' => $sami, 'kind' => 'advance', 'amount' => 800_000, 'date' => '2026-12-20']);
        self::assertResponseStatusCodeSame(422);
        self::assertStringContainsString('700,000', $result['errors'][0]);

        // Le solde paie le reste, par virement
        $balance = $this->api('POST', '/api/salary-payments', ['employeeId' => $sami, 'kind' => 'balance', 'date' => '2026-12-31', 'paymentMethod' => 'transfer']);
        self::assertSame(700_000, $balance['amount']);
        $month = $this->api('GET', '/api/payroll?month=2026-12');
        self::assertSame([950_000, 950_000, 0, 0], [$month['totalSalary'], $month['totalPaid'], $month['totalRemaining'], $month['toConfirm']]);

        // Les versements sont des charges payées du mois, catégorie Salaires
        $expenses = $this->api('GET', '/api/expenses?month=2026-12');
        self::assertCount(3, $expenses);
        self::assertSame('Salaire décembre 2026 – Sami', $expenses[2]['label'] ?? array_column($expenses, 'label')[2]);
        $this->api('DELETE', '/api/expenses/'.$expenses[0]['id']);
        self::assertResponseStatusCodeSame(422);

        // Annuler un versement depuis la paie supprime la charge
        $this->api('DELETE', '/api/salary-payments/'.$advance['id']);
        self::assertResponseStatusCodeSame(204);
        self::assertCount(2, $this->api('GET', '/api/expenses?month=2026-12'));

        $history = $this->api('GET', '/api/employees/'.$sami.'/payroll?month=2026-12');
        self::assertSame(['2026-12'], array_column($history['months'], 'month'));
        self::assertSame(150_000, $history['months'][0]['remaining']);
    }

    public function testBalanceNeedsASalaryAndEmployeesCannotSeePayroll(): void
    {
        $owner = $this->createCafe();
        $this->loginAs($owner);
        $karim = $this->api('POST', '/api/employees', ['name' => 'Karim'])['id'];
        $result = $this->api('POST', '/api/salary-payments', ['employeeId' => $karim, 'kind' => 'balance']);
        self::assertResponseStatusCodeSame(422);
        self::assertSame('Renseignez d\'abord le salaire du mois.', $result['errors'][0]);
        // Sans salaire connu, une avance reste possible
        $this->api('POST', '/api/salary-payments', ['employeeId' => $karim, 'kind' => 'advance', 'amount' => 50_000]);
        self::assertResponseStatusCodeSame(201);

        $password = $this->api('POST', '/api/accounts', ['email' => 'karim@example.test', 'role' => 'employee'])['temporaryPassword'];
        $this->logout();
        $this->useToken($this->api('POST', '/api/login', ['email' => 'karim@example.test', 'password' => $password])['token']);
        $this->api('GET', '/api/payroll');
        self::assertResponseStatusCodeSame(403);
    }

    public function testDepartureMidMonthGivesFinalPayslipAndDocuments(): void
    {
        $this->loginAs($this->createCafe());
        $id = $this->api('POST', '/api/employees', ['name' => 'Hédi', 'monthlySalary' => 1_300_000, 'salaryBasis' => 'gross', 'hiredOn' => '2024-01-01'])['id'];

        // Démission le 15 décembre : jours travaillés seulement, congés non pris, ni préavis ni indemnité
        $d = $this->api('GET', '/api/payroll/'.$id.'/departure?leftOn=2026-12-15&reason=resignation');
        self::assertResponseIsSuccessful();
        // Du mardi 1er au 15 décembre, sans les dimanches 6 et 13 : 13 jours travaillés sur 26
        self::assertSame([13, 13, 12, 600_000, 0, 0], [$d['workedDays'], $d['outsideDays'], $d['leaveDays'], $d['leavePay'], $d['noticePay'], $d['severance']]);
        self::assertSame(650_000 + 600_000, $d['slip']['gross']);

        // Licenciement d'un CDI : un mois de préavis et un jour par mois de présence (35 mois) proposés
        $d = $this->api('GET', '/api/payroll/'.$id.'/departure?leftOn=2026-12-15&reason=dismissal');
        self::assertSame([1_300_000, 1_750_000, 35], [$d['noticePay'], $d['severance'], $d['seniorityMonths']]);
        self::assertSame(650_000 + 600_000 + 1_300_000, $d['slip']['gross']);
        $lines = array_column($d['lines'], 'employee', 'code');
        self::assertSame(-650_000, $lines['outside']);
        self::assertSame(1_750_000, $lines['severance']);
        $taxed = $d['slip']['gross'] - $d['slip']['cnss'] - $d['slip']['irpp'] - $d['slip']['css'];
        self::assertSame($taxed + 1_750_000, $d['slip']['net']);

        // Une avance déjà versée est retirée du reste à payer ; le départ est enregistré avec une indemnité corrigée
        $this->api('POST', '/api/salary-payments', ['employeeId' => $id, 'kind' => 'advance', 'amount' => 200_000, 'date' => '2026-12-05']);
        $saved = $this->api('POST', '/api/payroll/'.$id.'/departure', ['leftOn' => '2026-12-15', 'reason' => 'dismissal', 'noticePay' => 1300, 'severancePay' => 2000]);
        self::assertResponseStatusCodeSame(201);
        self::assertSame([2_000_000, 200_000, $saved['slip']['net'] - 200_000], [$saved['severance'], $saved['paid'], $saved['remaining']]);

        // Le salarié quitte l'équipe ; le net de sortie est le salaire de décembre ; plus de paie après son départ
        self::assertFalse($this->api('GET', '/api/employees')[0]['active']);
        $row = $this->api('GET', '/api/payroll?month=2026-12')['employees'][0];
        self::assertSame([$saved['slip']['net'], true], [$row['salary'], $row['confirmed']]);
        self::assertSame([$id], array_column($this->api('POST', '/api/payroll/compute', ['month' => '2026-12'])['employees'], 'employeeId'));
        self::assertSame([], $this->api('POST', '/api/payroll/compute', ['month' => '2027-01'])['employees']);
        $hr = $this->api('GET', '/api/payroll/'.$id.'/hr?month=2027-02');
        self::assertSame(['2026-12', 'Licenciement'], [$hr['months'][0]['month'], $hr['employee']['exitReasonLabel']]);
        $slip = $this->api('GET', '/api/payroll/'.$id.'/payslip?month=2026-12');
        self::assertSame($saved['slip']['net'], $slip['slip']['net']);
        self::assertStringContainsString('Bulletin de sortie', $slip['notes'][0]);
        // Bulletins de la période en liste : le bulletin de sortie de décembre, aucun en janvier
        $period = $this->api('GET', '/api/payroll/payslips?month=2026-12');
        self::assertSame([false, [$id], [true], $saved['slip']['net']], [$period['closed'], array_column($period['payslips'], 'employeeId'), array_column($period['payslips'], 'exit'), $period['totals']['net']]);
        self::assertSame($slip['slip']['gross'], $period['payslips'][0]['gross']);
        self::assertSame([], $this->api('GET', '/api/payroll/payslips?month=2027-01')['payslips']);

        // Documents : reçu pour solde de tout compte et certificat de travail
        $this->rawGet('/api/payroll/'.$id.'/departure/receipt');
        $receipt = (string) $this->client->getResponse()->getContent();
        self::assertStringContainsString('Reçu pour solde de tout compte', $receipt);
        self::assertStringContainsString('15/12/2026', $receipt);
        $this->rawGet('/api/payroll/'.$id.'/certificate');
        self::assertStringContainsString('libre de tout engagement', (string) $this->client->getResponse()->getContent());

        // Liste RH : le salarié sorti reste visible, avec sa date et son motif de départ
        $person = $this->api('GET', '/api/payroll/people')['employees'][0];
        self::assertSame([$id, true, '2026-12-15', 'Licenciement'], [$person['employeeId'], $person['left'], $person['leftOn'], $person['exitReasonLabel']]);

        // Départ annulé : il revient dans l'équipe
        $this->api('DELETE', '/api/payroll/'.$id.'/departure');
        self::assertTrue($this->api('GET', '/api/employees')[0]['active']);
        self::assertSame([false, null], [($p = $this->api('GET', '/api/payroll/people')['employees'][0])['left'], $p['leftOn']]);
        $this->api('GET', '/api/payroll/'.$id.'/departure?leftOn=2023-12-01');
        self::assertResponseStatusCodeSame(422);
    }
}
