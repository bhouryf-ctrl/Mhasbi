<?php

namespace App\Tests\Functional;

final class AccountsTest extends ApiTestCase
{
    /** Se connecte ; avec un mot de passe provisoire, en choisit d'abord un (sinon tout est refusé sauf « Mon compte »). */
    private function signIn(string $email, string $password, bool $choosePassword = true): void
    {
        $this->logout();
        $data = $this->api('POST', '/api/login', ['email' => $email, 'password' => $password]);
        self::assertResponseIsSuccessful();
        $this->useToken($data['token']);
        if ($choosePassword && $this->api('GET', '/api/me')['mustChangePassword']) {
            $this->api('PATCH', '/api/me', ['currentPassword' => $password, 'newPassword' => $password.'-personnel']);
            self::assertResponseIsSuccessful();
        }
    }

    public function testOwnerCreatesAccountsWithTemporaryPasswords(): void
    {
        $owner = $this->createCafe();
        $this->loginAs($owner);
        $me = $this->api('GET', '/api/me');
        self::assertSame(['owner', 'Propriétaire', true], [$me['role'], $me['roleLabel'], $me['eveningSummary']]);

        $sami = $this->api('POST', '/api/employees', ['name' => 'Sami'])['id'];
        $created = $this->api('POST', '/api/accounts', ['email' => 'Sami@Example.test', 'name' => 'Sami', 'role' => 'employee', 'employeeId' => $sami]);
        self::assertResponseStatusCodeSame(201);
        self::assertMatchesRegularExpression('/^[a-z2-9]{4}-[a-z2-9]{4}-[a-z2-9]{4}$/', $created['temporaryPassword']);
        self::assertSame(['sami@example.test', 'employee', 'Sami', false], [$created['account']['email'], $created['account']['role'], $created['account']['employee'], $created['account']['eveningSummary']]);

        $this->api('POST', '/api/accounts', ['email' => 'sami@example.test', 'role' => 'manager']);
        self::assertResponseStatusCodeSame(422);
        $this->api('POST', '/api/accounts', ['email' => 'autre@example.test', 'role' => 'owner']);
        self::assertResponseStatusCodeSame(422);

        $accounts = $this->api('GET', '/api/accounts');
        self::assertSame(['owner', 'employee'], array_column($accounts, 'role'));
        self::assertTrue($accounts[0]['me']);

        // Le propriétaire ne peut pas se retirer ses propres droits
        $this->api('PUT', '/api/accounts/'.$accounts[0]['id'], ['role' => 'manager']);
        self::assertResponseStatusCodeSame(422);

        // L'employé doit changer son mot de passe provisoire avant tout le reste
        $this->signIn('sami@example.test', $created['temporaryPassword'], false);
        self::assertTrue($this->api('GET', '/api/me')['mustChangePassword']);
        $this->api('GET', '/api/my-planning');
        self::assertResponseStatusCodeSame(403);
        $this->api('PATCH', '/api/me', ['currentPassword' => 'faux', 'newPassword' => 'un-mot-de-passe-solide']);
        self::assertResponseStatusCodeSame(422);
        $me = $this->api('PATCH', '/api/me', ['currentPassword' => $created['temporaryPassword'], 'newPassword' => 'un-mot-de-passe-solide', 'name' => 'Sami B.']);
        self::assertSame(['Sami B.', 'employee', false], [$me['displayName'], $me['role'], $me['mustChangePassword']]);
        $this->api('GET', '/api/my-planning');
        self::assertResponseIsSuccessful();
        $this->signIn('sami@example.test', 'un-mot-de-passe-solide');
    }

    public function testOwnerChoosesWhatTheManagerAndStaffCanDo(): void
    {
        $owner = $this->createCafe();
        $this->loginAs($owner);
        $product = $this->api('GET', '/api/products')[0];
        $this->api('PATCH', '/api/products/'.$product['id'], ['shiftCheck' => true]);
        $manager = $this->api('POST', '/api/accounts', ['email' => 'gerant@example.test', 'role' => 'manager'])['temporaryPassword'];
        $staff = $this->api('POST', '/api/accounts', ['email' => 'serveur@example.test', 'role' => 'employee'])['temporaryPassword'];
        $settings = $this->api('PATCH', '/api/settings', ['managerSeesMoney' => false]);
        self::assertSame([false, false], [$settings['managerSeesMoney'], $settings['staffHandover']]);

        // Le gérant ne voit plus l'argent du mois, mais garde le travail du jour
        $this->signIn('gerant@example.test', $manager);
        self::assertFalse($this->api('GET', '/api/me')['canSeeMoney']);
        $this->api('GET', '/api/reports/month');
        self::assertResponseStatusCodeSame(403);
        $this->api('GET', '/api/treasury');
        self::assertResponseStatusCodeSame(403);
        $this->api('GET', '/api/stock');
        self::assertResponseIsSuccessful();

        // L'employé : pas de fin de service tant que le propriétaire ne l'a pas ouverte
        $this->signIn('serveur@example.test', $staff);
        self::assertFalse($this->api('GET', '/api/me')['canHandover']);
        $this->api('GET', '/api/handover');
        self::assertResponseStatusCodeSame(403);

        $this->loginAs($owner);
        $this->api('PATCH', '/api/settings', ['staffHandover' => true, 'managerSeesMoney' => true]);
        $this->signIn('serveur@example.test', $staff.'-personnel', false);
        self::assertTrue($this->api('GET', '/api/me')['canHandover']);
        $handover = $this->api('GET', '/api/handover');
        self::assertContains($product['name'], array_column($handover['products'], 'name'));
        self::assertSame('', $handover['products'][0]['display'], 'Le restant attendu reste caché pendant le comptage.');
        $this->api('POST', '/api/handover', ['service' => 'Matin', 'counts' => [['productId' => $product['id'], 'remaining' => 0]]]);
        self::assertResponseIsSuccessful();
        $this->api('GET', '/api/stock');
        self::assertResponseStatusCodeSame(403);
    }

    public function testAnEmployeeSendsDocumentsCountsCashAndSeesOnlyHisPlanning(): void
    {
        $owner = $this->createCafe();
        $this->loginAs($owner);
        $sami = $this->api('POST', '/api/employees', ['name' => 'Sami'])['id'];
        $amira = $this->api('POST', '/api/employees', ['name' => 'Amira'])['id'];
        $this->api('POST', '/api/shifts', ['employeeId' => $sami, 'date' => '2026-12-07', 'start' => '07:00', 'end' => '15:00']);
        $this->api('POST', '/api/shifts', ['employeeId' => $amira, 'date' => '2026-12-07', 'start' => '15:00', 'end' => '23:00']);
        $password = $this->api('POST', '/api/accounts', ['email' => 'sami@example.test', 'role' => 'employee', 'employeeId' => $sami])['temporaryPassword'];

        $this->signIn('sami@example.test', $password);
        $planning = $this->api('GET', '/api/my-planning?week=2026-12-08');
        self::assertTrue($planning['linked']);
        self::assertSame(['07:00'], array_column($planning['shifts'], 'start'));

        // Envoyer un ticket Z et compter la caisse : oui
        $closure = $this->upload('/api/closures', 1, ['register' => '1', 'businessDate' => '2026-12-07']);
        self::assertResponseStatusCodeSame(202);
        $this->upload('/api/invoices');
        self::assertResponseStatusCodeSame(202);
        $counted = $this->api('POST', '/api/closures/'.$closure['id'].'/cash-count', ['countedCash' => 152_000]);
        self::assertResponseIsSuccessful();
        self::assertSame(152_000, $counted['countedCash']);
        // … mais pas recompter, ni voir les chiffres, ni gérer l'équipe
        $this->api('POST', '/api/closures/'.$closure['id'].'/cash-count', ['countedCash' => 160_000]);
        self::assertResponseStatusCodeSame(422);
        foreach (['/api/dashboard', '/api/closures/'.$closure['id'], '/api/invoices', '/api/planning', '/api/summary', '/api/accounts'] as $forbidden) {
            $this->api('GET', $forbidden);
            self::assertResponseStatusCodeSame(403, $forbidden);
        }
        $this->api('PATCH', '/api/me', ['eveningSummary' => true]);
        self::assertResponseStatusCodeSame(422);

        // Le gérant voit qui a compté
        $this->loginAs($owner);
        self::assertSame('sami', $this->api('GET', '/api/closures/'.$closure['id'])['countedBy']);
    }

    public function testManagerRunsTheDayButNotTheAccounts(): void
    {
        $owner = $this->createCafe();
        $this->loginAs($owner);
        $password = $this->api('POST', '/api/accounts', ['email' => 'nadia@example.test', 'name' => 'Nadia', 'role' => 'manager'])['temporaryPassword'];
        $this->api('POST', '/api/accounts', ['email' => 'karim@example.test', 'name' => 'Karim', 'role' => 'employee']);

        $this->signIn('nadia@example.test', $password);
        $this->api('GET', '/api/dashboard');
        self::assertResponseIsSuccessful();
        $this->api('GET', '/api/planning');
        self::assertResponseIsSuccessful();
        $me = $this->api('PATCH', '/api/me', ['eveningSummary' => true]);
        self::assertTrue($me['eveningSummary']);
        // Le gérant active ou désactive les employés, sans plus
        $accounts = $this->api('GET', '/api/accounts');
        self::assertResponseIsSuccessful();
        $karim = self::byName($accounts, 'Karim', 'displayName');
        $this->api('PUT', '/api/accounts/'.$karim['id'], ['active' => false]);
        self::assertResponseIsSuccessful();
        $this->api('PUT', '/api/accounts/'.$karim['id'], ['role' => 'manager']);
        self::assertResponseStatusCodeSame(422);
        $this->api('PUT', '/api/accounts/'.self::byName($accounts, 'Nadia', 'displayName')['id'], ['active' => false]);
        self::assertResponseStatusCodeSame(422);
        $this->api('POST', '/api/accounts', ['email' => 'x@example.test', 'role' => 'employee']);
        self::assertResponseStatusCodeSame(403);
        $this->api('POST', '/api/accounts/'.$karim['id'].'/reset-password');
        self::assertResponseStatusCodeSame(403);
        $this->api('PATCH', '/api/settings', ['valuationMethod' => 'wavg']);
        self::assertResponseStatusCodeSame(403);
    }

    public function testDeactivatedAccountIsSignedOutAndResetPasswordWorks(): void
    {
        $owner = $this->createCafe();
        $this->loginAs($owner);
        $created = $this->api('POST', '/api/accounts', ['email' => 'karim@example.test', 'role' => 'employee']);
        $id = $created['account']['id'];
        $ownerToken = $this->api('POST', '/api/login', ['email' => $owner->getEmail(), 'password' => self::PASSWORD])['token'];

        $this->signIn('karim@example.test', $created['temporaryPassword']);
        $this->api('GET', '/api/me');
        self::assertResponseIsSuccessful();

        $this->useToken($ownerToken);
        $this->api('PUT', '/api/accounts/'.$id, ['active' => false]);
        self::assertResponseIsSuccessful();
        // Avec le bon mot de passe, le compte désactivé l'apprend ; avec un faux, rien ne trahit que l'adresse existe
        $refused = $this->api('POST', '/api/login', ['email' => 'karim@example.test', 'password' => $created['temporaryPassword'].'-personnel']);
        self::assertResponseStatusCodeSame(401);
        self::assertSame(['Votre accès a été retiré. Contactez le gérant.'], $refused['errors']);
        $guess = $this->api('POST', '/api/login', ['email' => 'karim@example.test', 'password' => 'n-importe-quoi-123']);
        self::assertSame(['E-mail ou mot de passe incorrect.'], $guess['errors']);

        $this->useToken($ownerToken);
        $this->api('PUT', '/api/accounts/'.$id, ['active' => true]);
        $reset = $this->api('POST', '/api/accounts/'.$id.'/reset-password');
        self::assertNotSame($created['temporaryPassword'], $reset['temporaryPassword']);
        $this->signIn('karim@example.test', $reset['temporaryPassword']);

        // Un autre établissement ne voit pas ces comptes
        $this->loginAs($this->createCafe('Autre café'));
        $this->api('PUT', '/api/accounts/'.$id, ['active' => false]);
        self::assertResponseStatusCodeSame(404);
    }

    public function testDailySummary(): void
    {
        $owner = $this->createCafe();
        $this->loginAs($owner);
        $closure = $this->upload('/api/closures', 1, ['register' => '1', 'businessDate' => '2026-12-07']);
        $this->api('PUT', '/api/closures/'.$closure['id'], ['totalCollected' => 200_000, 'cashAmount' => 150_000, 'cardAmount' => 50_000, 'lines' => []]);
        $this->api('POST', '/api/closures/'.$closure['id'].'/cash-count', ['countedCash' => 148_500]);
        $sami = $this->api('POST', '/api/employees', ['name' => 'Sami'])['id'];
        $this->api('POST', '/api/shifts', ['employeeId' => $sami, 'date' => '2026-12-08', 'start' => '07:00', 'end' => '15:00']);

        $summary = $this->api('GET', '/api/summary?date=2026-12-07');
        self::assertSame([200_000, -1_500], [$summary['revenue'], $summary['cashGap']]);
        self::assertSame('Sami', $summary['tomorrow'][0]['employee']);
        self::assertStringContainsString('lundi 7 décembre', $summary['text']);
        self::assertStringContainsString('écart −1,500 DT', $summary['text']);
        self::assertStringContainsString('Demain : Sami 07:00–15:00', $summary['text']);
    }

    public function testTipsAreNotedAtTheCashClosingAsTheOwnerChose(): void
    {
        $owner = $this->createCafe();
        $this->loginAs($owner);
        $sami = $this->api('POST', '/api/employees', ['name' => 'Sami', 'monthlySalary' => 900_000])['id'];
        $amira = $this->api('POST', '/api/employees', ['name' => 'Amira'])['id'];
        $this->api('POST', '/api/shifts', ['employeeId' => $sami, 'date' => '2026-12-07', 'start' => '07:00', 'end' => '15:00']);
        $this->api('POST', '/api/shifts', ['employeeId' => $amira, 'date' => '2026-12-07', 'start' => '15:00', 'end' => '23:00']);
        $settings = $this->api('PATCH', '/api/settings', ['tipsTo' => 'server', 'tipsPayout' => 'payslip']);
        self::assertSame(['server', 'payslip'], [$settings['tipsTo'], $settings['tipsPayout']]);
        $password = $this->api('POST', '/api/accounts', ['email' => 'sami@example.test', 'role' => 'employee', 'employeeId' => $sami])['temporaryPassword'];

        // Le serveur ferme la caisse : les pourboires sont pour lui, ajoutés à sa paie
        $this->signIn('sami@example.test', $password);
        $closure = $this->upload('/api/closures', 1, ['register' => '1', 'businessDate' => '2026-12-07']);
        $counted = $this->api('POST', '/api/closures/'.$closure['id'].'/cash-count', ['countedCash' => 150_000, 'tips' => 12_000]);
        self::assertResponseIsSuccessful();
        self::assertSame('payslip', $counted['tips']['payout']);
        self::assertSame([[$sami, 12_000]], array_map(static fn ($s) => [$s['employeeId'], $s['amount']], $counted['tips']['shares']));

        $this->logout();
        $this->loginAs($owner);
        $row = array_values(array_filter($this->api('GET', '/api/payroll?month=2026-12')['employees'], static fn ($r) => $r['employeeId'] === $sami))[0];
        self::assertSame(12_000, $row['tips']);
        // Pourboires dans le brut du bulletin : CNSS et impôt retenus dessus, le net monte de moins de 12 DT
        self::assertSame(908_397, $row['remaining']);
        self::assertSame(908_397, $row['salary']);

        // Partagés entre l'équipe du jour, en espèces : le nouveau montant remplace l'ancien
        $this->api('PATCH', '/api/settings', ['tipsTo' => 'team', 'tipsPayout' => 'cash']);
        $counted = $this->api('POST', '/api/closures/'.$closure['id'].'/cash-count', ['countedCash' => 150_000, 'tips' => 20_000]);
        self::assertSame('cash', $counted['tips']['payout']);
        self::assertEqualsCanonicalizing([10_000, 10_000], array_column($counted['tips']['shares'], 'amount'));
        self::assertSame(1, \count($this->api('GET', '/api/tips?month=2026-12')['pools']));
        $row = array_values(array_filter($this->api('GET', '/api/payroll?month=2026-12')['employees'], static fn ($r) => $r['employeeId'] === $sami))[0];
        self::assertSame(0, $row['tips']);
    }
}
