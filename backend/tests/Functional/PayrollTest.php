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

    public function testSpreadAdvanceIsFullyTakenBackWhenTheEmployeeLeaves(): void
    {
        $this->loginAs($this->createCafe());
        $id = $this->api('POST', '/api/employees', ['name' => 'Hédi', 'monthlySalary' => 1_300_000, 'salaryBasis' => 'gross', 'hiredOn' => '2024-01-01'])['id'];
        // 600 DT donnés en décembre, retirés sur décembre, janvier et février
        $this->api('POST', '/api/salary-payments', ['employeeId' => $id, 'kind' => 'advance', 'amount' => 600_000, 'months' => 3, 'date' => '2026-12-05', 'month' => '2026-12']);
        self::assertResponseStatusCodeSame(201);

        // Il part le 15 décembre : les parts de janvier et de février sont retirées du solde de tout compte
        $url = '/api/payroll/'.$id.'/departure';
        $d = $this->api('GET', $url.'?leftOn=2026-12-15&reason=resignation');
        self::assertSame([200_000, 400_000, $d['slip']['net'] - 600_000], [$d['paid'], $d['laterAdvances'], $d['remaining']]);
        $this->api('POST', $url, ['leftOn' => '2026-12-15', 'reason' => 'resignation']);
        self::assertResponseStatusCodeSame(201);
        $row = $this->api('GET', '/api/payroll?month=2026-12')['employees'][0];
        self::assertSame([600_000, $d['remaining']], [$row['paid'], $row['remaining']]);
        self::assertSame([], $this->api('GET', '/api/payroll?month=2027-01')['employees']);
        $this->rawGet($url.'/receipt');
        self::assertStringContainsString('parts des mois suivants', (string) $this->client->getResponse()->getContent());
        // Le solde ne peut pas dépasser ce qui reste vraiment dû
        $this->api('POST', '/api/salary-payments', ['employeeId' => $id, 'kind' => 'balance', 'amount' => $d['remaining'] + 1, 'month' => '2026-12', 'date' => '2026-12-15']);
        self::assertResponseStatusCodeSame(422);

        // Départ annulé : chaque part revient à son mois
        $this->api('DELETE', $url);
        self::assertSame(200_000, $this->api('GET', '/api/payroll?month=2026-12')['employees'][0]['paid']);
        self::assertSame(200_000, $this->api('GET', '/api/payroll?month=2027-02')['employees'][0]['paid']);

        // Avance plus grande que le net de sortie : le reste est dû par le salarié
        $d = $this->api('GET', $url.'?leftOn=2026-12-01&reason=resignation&noticePay=0');
        $this->api('POST', '/api/salary-payments', ['employeeId' => $id, 'kind' => 'advance', 'amount' => 900_000, 'months' => 2, 'date' => '2026-12-06', 'month' => '2027-03']);
        $after = $this->api('GET', $url.'?leftOn=2026-12-01&reason=resignation&noticePay=0');
        self::assertSame($d['remaining'] - 900_000, $after['remaining']);
        self::assertLessThan(0, $after['remaining']);
        self::assertStringContainsString('doit encore', $after['notes'][0]);
    }

    public function testPayrollCampaignChecksValidationBonusChangesAndJournal(): void
    {
        $this->loginAs($this->createCafe('Café Campagne'));
        $sami = $this->api('POST', '/api/employees', ['name' => 'Sami', 'role' => 'Serveur', 'monthlySalary' => 1_000_000, 'salaryBasis' => 'gross', 'hiredOn' => '2025-01-01'])['id'];
        $nadia = $this->api('POST', '/api/employees', ['name' => 'Nadia', 'role' => 'Cuisine', 'monthlySalary' => 900_000, 'salaryBasis' => 'gross', 'hiredOn' => '2025-01-01'])['id'];
        $month = '2026-11';

        // Contrôles : n° CNSS manquants ; barème daté du mois
        $c = $this->api('GET', '/api/payroll/campaign?month='.$month);
        self::assertNull($c['computed']);
        self::assertSame('2025-01', $c['rates']['since']);
        self::assertContains('N° CNSS manquant : il doit figurer sur le bulletin et la déclaration.', array_column($c['checks'], 'message'));

        // Valider avant de calculer, ou avec un faux mot de passe : refusé
        $this->api('POST', '/api/payroll/validate', ['month' => $month, 'password' => self::PASSWORD]);
        self::assertResponseStatusCodeSame(422);
        $this->api('POST', '/api/payroll/compute', ['month' => $month]);
        $this->api('POST', '/api/payroll/validate', ['month' => $month, 'password' => 'faux']);
        self::assertResponseStatusCodeSame(422);
        $this->api('POST', '/api/payroll/validate', ['month' => $month, 'password' => self::PASSWORD]);
        self::assertResponseIsSuccessful();
        self::assertNotNull($this->api('GET', '/api/payroll/campaign?month='.$month)['validated']);

        // Prime pour tous : ajoutée à chacun, et la validation est à refaire
        $bonus = $this->api('POST', '/api/payroll/bonus-all', ['month' => $month, 'amount' => 50, 'label' => 'Prime de l\'Aïd']);
        self::assertSame(100_000, $bonus['total']);
        self::assertSame(50_000, $this->api('GET', '/api/payroll/'.$sami.'/payslip?month='.$month)['extra']['bonus']);
        self::assertNull($this->api('GET', '/api/payroll/campaign?month='.$month)['validated']);
        $this->api('POST', '/api/payroll/close', ['month' => $month]);
        self::assertResponseStatusCodeSame(422);

        // Écriture comptable équilibrée, ventilée par poste
        $j = $this->api('GET', '/api/payroll/journal?month='.$month);
        self::assertTrue($j['balanced']);
        self::assertSame($j['totalDebit'], $j['totalCredit']);
        self::assertEqualsCanonicalizing(['Cuisine', 'Serveur'], array_values(array_unique(array_filter(array_column($j['lines'], 'service')))));
        self::assertContains('640', array_column($j['lines'], 'account'));
        self::assertContains('425', array_column($j['lines'], 'account'));

        // Augmentation prévue : refusée pour le mois en cours, acceptée pour un mois à venir
        $this->api('POST', '/api/payroll/'.$nadia.'/salary-changes', ['month' => (new \DateTimeImmutable('today'))->format('Y-m'), 'salary' => 1000]);
        self::assertResponseStatusCodeSame(422);
        $next = (new \DateTimeImmutable('first day of next month'))->format('Y-m');
        $change = $this->api('POST', '/api/payroll/'.$nadia.'/salary-changes', ['month' => $next, 'salary' => 1000, 'note' => 'Augmentation annuelle']);
        self::assertResponseStatusCodeSame(201);
        self::assertFalse($change['applied']);
        self::assertSame(900_000, $this->api('GET', '/api/payroll/'.$nadia.'/hr')['employee']['monthlySalary']);
        self::assertCount(1, $this->api('GET', '/api/payroll/campaign?month='.$month)['upcomingChanges']);

        // Coût d'une augmentation de 50 DT : plus de 50 DT pour le café
        $sim = $this->api('POST', '/api/payroll/'.$nadia.'/salary-simulation', ['month' => $next, 'salary' => 950]);
        self::assertResponseIsSuccessful();
        self::assertSame(50_000, $sim['diff']['gross']);
        self::assertGreaterThan(50_000, $sim['diff']['employerCost']);
        self::assertSame($sim['diff']['employerCost'] * 12, $sim['perYear']);

        // Alertes : fin de période d'essai et visite médicale
        $soon = (new \DateTimeImmutable('today'))->modify('+5 days')->format('Y-m-d');
        $this->api('PUT', '/api/payroll/'.$sami.'/details', ['contractType' => 'cdi', 'trialEnd' => $soon, 'medicalDue' => $soon]);
        $alerts = $this->api('GET', '/api/payroll/alerts')['alerts'];
        $kinds = array_column(array_filter($alerts, static fn ($a) => $a['employeeId'] === $sami), 'kind');
        self::assertContains('trial', $kinds);
        self::assertContains('medical', $kinds);
        self::assertTrue(array_values(array_filter($alerts, static fn ($a) => 'trial' === $a['kind']))[0]['urgent']);

        // Barème lisible
        $rates = $this->api('GET', '/api/payroll/rates');
        self::assertSame(['cnss', 9.18], [$rates['tables'][0]['key'], round($rates['tables'][0]['rows'][0]['values'][0], 2)]);
    }

    public function testHireMonthIsPaidFromTheArrivalDay(): void
    {
        $this->loginAs($this->createCafe());
        $id = $this->api('POST', '/api/employees', ['name' => 'Rim', 'monthlySalary' => 1_300_000, 'salaryBasis' => 'gross', 'hiredOn' => '2026-12-21'])['id'];

        // Arrivée le lundi 21 décembre : du 21 au 31, sans le dimanche 27, 10 jours travaillés sur 26
        $p = $this->api('GET', '/api/payroll/'.$id.'/payslip?month=2026-12');
        self::assertResponseIsSuccessful();
        self::assertSame(16, $p['slip']['outsideDays']);
        self::assertSame(1_300_000 - 800_000, $p['slip']['gross']);
        self::assertSame(10, $p['days']['paid']);
        self::assertStringContainsString('Mois d\'embauche', implode(' ', $p['notes']));

        // Le mois suivant est payé en entier
        self::assertSame(0, $this->api('GET', '/api/payroll/'.$id.'/payslip?month=2027-01')['slip']['outsideDays']);
    }
}
