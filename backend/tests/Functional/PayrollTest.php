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
}
