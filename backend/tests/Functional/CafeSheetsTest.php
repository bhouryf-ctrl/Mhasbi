<?php

namespace App\Tests\Functional;

/**
 * Les feuilles papier d'un salon de thé remplacées : planning par poste, feuille de présence,
 * comptage des ventes par service, passation du stock en fin de service.
 */
final class CafeSheetsTest extends ApiTestCase
{
    public function testPlanningIsGeneratedPostByPost(): void
    {
        $this->loginAs($this->createCafe());
        $month = (new \DateTimeImmutable('first day of +2 months'))->format('Y-m');
        $every = [1, 1, 1, 1, 1, 1, 1];
        $rules = $this->api('PUT', '/api/planning/rules', [
            'shifts' => [
                ['label' => 'Matin', 'start' => '07:00', 'end' => '15:00', 'kind' => 'morning', 'staff' => [0, 0, 0, 0, 0, 0, 0], 'posts' => [['name' => 'Caissier', 'staff' => $every], ['name' => 'Chicha', 'staff' => $every]]],
                ['label' => 'Soir', 'start' => '15:00', 'end' => '23:00', 'kind' => 'evening', 'staff' => [0, 0, 0, 0, 0, 0, 0], 'posts' => [['name' => 'Caissier', 'staff' => $every], ['name' => 'Chicha', 'staff' => $every]]],
            ],
            'minRestHours' => 11, 'maxWeeklyHours' => 48, 'restDaysPerWeek' => 1,
        ]);
        // L'effectif du service est la somme des postes
        self::assertSame([2, 2, 2, 2, 2, 2, 2], $rules['shifts'][0]['staff']);
        self::assertSame(['Caissier', 'Chicha'], array_column($rules['shifts'][0]['posts'], 'name'));

        $posts = ['Saber' => ['Caissier'], 'Aymen' => ['Caissier'], 'Hassen' => ['Caissier', 'Chicha'], 'Mohamed' => ['Chicha'], 'Imed' => ['Chicha']];
        $ids = [];
        foreach ($posts as $name => $p) {
            $e = $this->api('POST', '/api/employees', ['name' => $name, 'role' => $p[0], 'posts' => $p]);
            self::assertSame($p, $e['posts']);
            $ids[$e['id']] = $p;
        }

        $result = $this->api('POST', '/api/planning/generate', ['month' => $month]);
        self::assertResponseStatusCodeSame(201);
        self::assertSame(0, $result['unfilled']);
        $week = $this->api('GET', '/api/planning?week='.$month.'-15');
        self::assertCount(28, $week['shifts']);
        foreach ($week['shifts'] as $s) {
            // Chacun tient seulement un poste qu'il sait tenir
            self::assertContains($s['post'], $ids[$s['employeeId']], $s['employee'].' '.$s['date']);
        }
        foreach (['Caissier', 'Chicha'] as $post) {
            self::assertCount(14, array_filter($week['shifts'], static fn ($s) => $s['post'] === $post));
        }

        // Poste choisi à la main, recopié avec la semaine
        $shift = $this->api('PUT', '/api/shifts/'.$week['shifts'][0]['id'], ['date' => $week['shifts'][0]['date'], 'start' => '07:00', 'end' => '15:00', 'post' => 'Serveur']);
        self::assertSame('Serveur', $shift['post']);
    }

    public function testAttendanceSheetFeedsThePayroll(): void
    {
        $this->loginAs($this->createCafe());
        $saber = $this->api('POST', '/api/employees', ['name' => 'Saber', 'monthlySalary' => 780000])['id'];
        $today = new \DateTimeImmutable('today');
        $morning = $this->api('POST', '/api/shifts', ['employeeId' => $saber, 'date' => $today->format('Y-m-d'), 'start' => '07:00', 'end' => '15:00', 'post' => 'Caissier']);
        $yesterday = $this->api('POST', '/api/shifts', ['employeeId' => $saber, 'date' => $today->modify('-1 day')->format('Y-m-d'), 'start' => '07:00', 'end' => '15:00']);
        $tomorrow = $this->api('POST', '/api/shifts', ['employeeId' => $saber, 'date' => $today->modify('+1 day')->format('Y-m-d'), 'start' => '07:00', 'end' => '15:00']);

        self::assertSame('present', $this->api('PUT', "/api/shifts/{$morning['id']}/attendance", ['status' => 'present'])['attendance']);
        $absent = $this->api('PUT', "/api/shifts/{$yesterday['id']}/attendance", ['status' => 'absent', 'note' => 'Malade']);
        self::assertSame(['absent', 'Malade'], [$absent['attendance'], $absent['attendanceNote']]);

        // Pas de pointage à l'avance, ni de statut inconnu
        $this->api('PUT', "/api/shifts/{$tomorrow['id']}/attendance", ['status' => 'present']);
        self::assertResponseStatusCodeSame(422);
        $this->api('PUT', "/api/shifts/{$morning['id']}/attendance", ['status' => 'sick']);
        self::assertResponseStatusCodeSame(422);

        $row = self::byName($this->api('GET', '/api/payroll?month='.$today->modify('-1 day')->format('Y-m'))['employees'], 'Saber');
        self::assertSame(1, $row['absences']);
        // Salaire proposé : le net du bulletin, absence retenue comme sur le bulletin (un jour = brut / 26)
        $slip = $this->api('GET', '/api/payroll/'.$saber.'/payslip?month='.$today->modify('-1 day')->format('Y-m'));
        self::assertSame($slip['slip']['net'], $row['payslipNet']);
        // Le salaire à verser proposé est le net à payer du bulletin, pas le salaire de base
        self::assertSame($slip['slip']['net'], $row['salary']);
        self::assertGreaterThan(0, $row['absenceDeduction']);

        // Pointage effacé
        self::assertNull($this->api('PUT', "/api/shifts/{$yesterday['id']}/attendance", ['status' => null])['attendance']);
    }

    public function testSalesAreCountedByServiceWithoutRegister(): void
    {
        $this->loginAs($this->createCafe());
        $this->api('PATCH', '/api/settings', ['salesCountEnabled' => true]);
        $articles = $this->api('GET', '/api/articles');
        $express = self::byName($articles, 'Expresso');
        $cappuccino = self::byName($articles, 'Cappuccino');
        $date = (new \DateTimeImmutable('today'))->format('Y-m-d');

        $closure = $this->api('POST', '/api/closures/count', ['businessDate' => $date, 'register' => 'Matin', 'lines' => [
            ['articleId' => $express['id'], 'quantity' => 35],
            ['articleId' => $cappuccino['id'], 'quantity' => 12],
            ['articleId' => self::byName($articles, 'Thé')['id'], 'quantity' => 0],
        ], 'countedCash' => 100000]);
        self::assertResponseStatusCodeSame(201);
        self::assertSame(['validated', 'Matin', 0], [$closure['status'], $closure['register'], $closure['pageCount']]);
        self::assertCount(2, $closure['lines']);
        self::assertSame(35 * $express['salePrice'] + 12 * $cappuccino['salePrice'], $closure['totalCollected']);

        // Le soir est un autre comptage ; deux fois le matin, c'est un doublon
        $this->api('POST', '/api/closures/count', ['businessDate' => $date, 'register' => 'Soir', 'lines' => [['articleId' => $express['id'], 'quantity' => 20]]]);
        self::assertResponseStatusCodeSame(201);
        $duplicate = $this->api('POST', '/api/closures/count', ['businessDate' => $date, 'register' => 'Matin', 'lines' => [['articleId' => $express['id'], 'quantity' => 1]]]);
        self::assertResponseStatusCodeSame(422);
        self::assertStringContainsString('déjà clôturé', $duplicate['errors'][0]);

        // Clôture rouverte dont le total encaissé ne recoupe plus les ventes : validation sur confirmation seulement
        $evening = self::byName(array_map(static fn ($c) => $c + ['name' => $c['register']], $this->api('GET', '/api/closures')), 'Soir');
        $this->api('POST', "/api/closures/{$evening['id']}/reopen");
        $this->api('PUT', "/api/closures/{$evening['id']}", ['totalCollected' => 1000, 'cashAmount' => 1000, 'cardAmount' => 0]);
        $refused = $this->api('POST', "/api/closures/{$evening['id']}/validate");
        self::assertResponseStatusCodeSame(422);
        self::assertStringContainsString('ne correspond pas', $refused['errors'][0]);
        self::assertSame('validated', $this->api('POST', "/api/closures/{$evening['id']}/validate", ['confirm' => true])['status']);

        // Le stock a été déduit par les recettes (café en grain, lait)
        $coffee = self::byName($this->api('GET', '/api/products'), 'Café en grain');
        self::assertLessThan(0, $coffee['quantity']);

        $this->api('POST', '/api/closures/count', ['businessDate' => $date, 'register' => 'Nuit', 'lines' => []]);
        self::assertResponseStatusCodeSame(422);
    }

    public function testShiftHandoverRecordsBreakageAndGaps(): void
    {
        $this->loginAs($this->createCafe());
        $glass = $this->api('POST', '/api/products', ['name' => 'Verre à thé', 'unit' => 'u', 'shiftCheck' => true]);
        self::assertTrue($glass['shiftCheck']);
        // Stock de départ : 60 verres
        $this->api('POST', '/api/inventory', ['counts' => [['productId' => $glass['id'], 'counted' => 60]]]);

        // Fin du matin : 3 cassés, 55 restants → 2 verres manquent
        $handover = $this->api('POST', '/api/handover', ['service' => 'Matin', 'counts' => [['productId' => $glass['id'], 'remaining' => 55, 'broken' => 3]]]);
        self::assertResponseIsSuccessful();
        $row = $handover['rows'][0];
        self::assertSame([60, 3, 57, 55, -2], [$row['before'], $row['broken'], $row['expected'], $row['remaining'], $row['gap']]);
        self::assertSame(55, self::byName($this->api('GET', '/api/products'), 'Verre à thé')['quantity']);

        $movements = $this->api('GET', '/api/stock/'.$glass['id'].'/movements');
        self::assertContains('Casse · Matin', array_column($movements['movements'] ?? $movements, 'reason'));

        $this->api('POST', '/api/handover', ['service' => 'Soir', 'counts' => [['productId' => $glass['id'], 'remaining' => -1]]]);
        self::assertResponseStatusCodeSame(422);
    }

    public function testSalesCountIsAnExtensionGivenToChosenAccounts(): void
    {
        $owner = $this->createCafe();
        $this->loginAs($owner);
        // Ouvert d'office au propriétaire d'un nouvel établissement (réglages de départ) ; il peut le fermer
        self::assertTrue($this->api('GET', '/api/me')['canCountSales']);
        $this->api('PATCH', '/api/settings', ['salesCountEnabled' => false]);
        $this->api('GET', '/api/closures/count-sheet');
        self::assertResponseStatusCodeSame(422);
        self::assertFalse($this->api('GET', '/api/me')['canCountSales']);

        $sami = $this->api('POST', '/api/accounts', ['email' => 'sami-count@example.test', 'role' => 'employee']);
        $lina = $this->api('POST', '/api/accounts', ['email' => 'lina-count@example.test', 'role' => 'employee']);
        $settings = $this->api('PATCH', '/api/settings', ['salesCountEnabled' => true, 'salesCountAccountIds' => [$sami['account']['id']]]);
        self::assertSame([true, [$sami['account']['id']]], [$settings['salesCountEnabled'], $settings['salesCountAccountIds']]);
        self::assertTrue($this->api('GET', '/api/me')['canCountSales']);

        // L'employé choisi voit la feuille et compte ; le gérant vérifie avant que le stock bouge
        $this->signInWith('sami-count@example.test', $sami['temporaryPassword']);
        self::assertTrue($this->api('GET', '/api/me')['canCountSales']);
        $sheet = $this->api('GET', '/api/closures/count-sheet');
        self::assertResponseIsSuccessful();
        self::assertSame(['Matin', 'Soir'], array_column($sheet['services'], 'label'));
        $express = self::byName($sheet['articles'], 'Expresso');
        $closure = $this->api('POST', '/api/closures/count', ['register' => 'Matin', 'lines' => [['articleId' => $express['id'], 'quantity' => 10]]]);
        self::assertResponseStatusCodeSame(201);
        self::assertSame('to_verify', $closure['status']);
        // Deuxième envoi du même service (double appui) : refusé tant que le gérant n'a pas vérifié le premier
        $again = $this->api('POST', '/api/closures/count', ['register' => 'Matin', 'lines' => [['articleId' => $express['id'], 'quantity' => 10]]]);
        self::assertResponseStatusCodeSame(422);
        self::assertStringContainsString('attend la vérification', $again['errors'][0]);
        // Pas de comptage pour une date ancienne
        $this->api('POST', '/api/closures/count', ['businessDate' => (new \DateTimeImmutable('-10 days'))->format('Y-m-d'), 'register' => 'Soir', 'lines' => [['articleId' => $express['id'], 'quantity' => 1]]]);
        self::assertResponseStatusCodeSame(422);
        // mais pas le reste du travail du gérant
        $this->api('GET', '/api/articles');
        self::assertResponseStatusCodeSame(403);

        // Un employé non choisi ne peut pas compter
        $this->signInWith('lina-count@example.test', $lina['temporaryPassword']);
        self::assertFalse($this->api('GET', '/api/me')['canCountSales']);
        $this->api('POST', '/api/closures/count', ['register' => 'Soir', 'lines' => [['articleId' => $express['id'], 'quantity' => 1]]]);
        self::assertResponseStatusCodeSame(422);

        // Un compte d'un autre établissement est refusé
        $this->loginAs($owner);
        $other = $this->createCafe('Autre café');
        $this->api('PATCH', '/api/settings', ['salesCountAccountIds' => [$other->getId()]]);
        self::assertResponseStatusCodeSame(422);
    }

    private function signInWith(string $email, string $password): void
    {
        $this->logout();
        $this->useToken($this->api('POST', '/api/login', ['email' => $email, 'password' => $password])['token']);
        $this->api('PATCH', '/api/me', ['currentPassword' => $password, 'newPassword' => $password.'-personnel']);
    }
}
