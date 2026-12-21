<?php

namespace App\Tests\Functional;

use App\Service\Payroll\TunisianPayroll;

/**
 * Outil RH de bout en bout : invitation par e-mail, demandes de l'employé (arrêt maladie avec photo, congé),
 * réponse du gérant, puis bulletin de paie du propriétaire avec les journées retenues.
 */
final class StaffRequestTest extends ApiTestCase
{
    private function signIn(string $email, string $password): void
    {
        $this->logout();
        $this->useToken($this->api('POST', '/api/login', ['email' => $email, 'password' => $password])['token']);
        self::assertResponseIsSuccessful();
        $this->api('PATCH', '/api/me', ['currentPassword' => $password, 'newPassword' => $password.'-personnel']);
        self::assertResponseIsSuccessful();
    }

    public function testRequestsFlowIntoThePayslip(): void
    {
        $owner = $this->createCafe('Café RH');
        $this->loginAs($owner);
        $sami = $this->api('POST', '/api/employees', ['name' => 'Sami', 'monthlySalary' => 1_300_000, 'hiredOn' => '2026-01-01'])['id'];
        $this->api('PUT', '/api/employees/'.$sami, ['name' => 'Sami', 'monthlySalary' => 1_300_000, 'hiredOn' => '2026-01-01', 'salaryBasis' => 'gross', 'cnssNumber' => '12345678-01']);
        self::assertSame(['gross', '12345678-01'], [$this->api('GET', '/api/employees')[0]['salaryBasis'], $this->api('GET', '/api/employees')[0]['cnssNumber']]);
        $nadia = $this->api('POST', '/api/employees', ['name' => 'Nadia'])['id'];

        // Invitation : nom du café, liens de l'appli, identifiant et mot de passe provisoire
        $created = $this->api('POST', '/api/accounts', ['email' => 'sami@example.test', 'name' => 'Sami', 'role' => 'employee', 'employeeId' => $sami, 'invite' => true]);
        self::assertResponseStatusCodeSame(201);
        self::assertSame('Café RH : votre accès à Mhasbi', $created['invitationSubject']);
        foreach (['Café RH', 'Identifiant : sami@example.test', 'Mot de passe provisoire : '.$created['temporaryPassword'], '/app/?email=sami%40example.test', 'Ajouter à l\'écran d\'accueil'] as $part) {
            self::assertStringContainsString($part, $created['invitation']);
        }
        // Pas de serveur d'envoi dans les tests : l'appli proposera de partager le message
        self::assertFalse($created['emailSent']);
        // Renvoyer l'invitation : nouveau mot de passe, l'ancien ne marche plus
        $again = $this->api('POST', '/api/accounts/'.$created['account']['id'].'/invite');
        self::assertNotSame($created['temporaryPassword'], $again['temporaryPassword']);
        $this->api('POST', '/api/accounts/'.$owner->getId().'/invite');
        self::assertResponseStatusCodeSame(422);
        $managerPassword = $this->api('POST', '/api/accounts', ['email' => 'nadia@example.test', 'name' => 'Nadia', 'role' => 'manager', 'employeeId' => $nadia])['temporaryPassword'];

        // Planning de novembre : absent le 2 (couvert par l'arrêt) et le 20 (sans justificatif)
        foreach (['2026-11-02', '2026-11-20'] as $day) {
            $shift = $this->api('POST', '/api/shifts', ['employeeId' => $sami, 'date' => $day, 'start' => '07:00', 'end' => '15:00']);
            $this->api('PUT', '/api/shifts/'.$shift['id'].'/attendance', ['status' => 'absent']);
            self::assertResponseIsSuccessful();
        }

        // L'employé envoie son arrêt maladie (photo) et une demande de congé
        $this->signIn('sami@example.test', $again['temporaryPassword']);
        $sick = $this->upload('/api/staff-requests', 1, ['kind' => 'sick', 'startDate' => '2026-11-02', 'endDate' => '2026-11-03', 'note' => 'Grippe']);
        self::assertResponseStatusCodeSame(201);
        self::assertSame(['sick', 'pending', 'Sami', 2, 1, true, false], [$sick['kind'], $sick['status'], $sick['person'], $sick['days'], $sick['files'], $sick['canCancel'], $sick['canDecide']]);
        $leave = $this->api('POST', '/api/staff-requests', ['kind' => 'leave', 'startDate' => '2026-11-16', 'endDate' => '2026-11-18']);
        self::assertSame(3, $leave['days']);
        $overlap = $this->api('POST', '/api/staff-requests', ['kind' => 'leave', 'startDate' => '2026-11-18', 'endDate' => '2026-11-19']);
        self::assertResponseStatusCodeSame(422);
        self::assertStringContainsString('déjà dans une demande', $overlap['errors'][0]);
        $this->api('POST', '/api/staff-requests', ['kind' => 'document']);
        self::assertResponseStatusCodeSame(422);
        $mine = $this->api('GET', '/api/staff-requests');
        self::assertCount(2, $mine['requests']);
        self::assertSame(0, $mine['toDecide']);
        self::assertSame(['year' => 2026, 'acquired' => 12, 'taken' => 0, 'pending' => 3, 'remaining' => 12], $mine['balance']);
        $this->api('PUT', '/api/staff-requests/'.$sick['id'].'/decision', ['status' => 'approved']);
        self::assertResponseStatusCodeSame(422);
        // L'employé ne voit pas la paie
        $this->api('GET', '/api/payroll/'.$sami.'/payslip?month=2026-11');
        self::assertResponseStatusCodeSame(403);
        // Une demande annulée tant qu'elle attend
        $unpaid = $this->api('POST', '/api/staff-requests', ['kind' => 'unpaid', 'startDate' => '2026-12-28']);
        $this->api('DELETE', '/api/staff-requests/'.$unpaid['id']);
        self::assertResponseStatusCodeSame(204);

        // Le gérant voit les demandes de l'employé, l'arrêt joint, et répond
        $this->signIn('nadia@example.test', $managerPassword);
        $list = $this->api('GET', '/api/staff-requests?status=pending');
        self::assertSame(2, $list['toDecide']);
        self::assertSame(2, $this->api('GET', '/api/alerts')['staffRequests']);
        $this->rawGet('/api/staff-requests/'.$sick['id'].'/files/1');
        self::assertResponseIsSuccessful();
        self::assertSame('image/png', $this->client->getResponse()->headers->get('Content-Type'));
        $decided = $this->api('PUT', '/api/staff-requests/'.$sick['id'].'/decision', ['status' => 'approved', 'answer' => 'Bon rétablissement']);
        self::assertSame(['approved', 'Nadia'], [$decided['status'], $decided['decidedBy']]);
        $approvedLeave = $this->api('PUT', '/api/staff-requests/'.$leave['id'].'/decision', ['status' => 'approved']);
        self::assertSame(['approved', 8], [$approvedLeave['status'], $approvedLeave['balance']['remaining']]);
        // Le congé du gérant lui-même attend le propriétaire
        $own = $this->api('POST', '/api/staff-requests', ['kind' => 'leave', 'startDate' => '2026-12-29']);
        self::assertFalse($own['canDecide']);

        // Le propriétaire répond au gérant et voit tout
        $this->loginAs($owner);
        $all = $this->api('GET', '/api/staff-requests');
        self::assertSame(1, $all['toDecide']);
        self::assertCount(4, $all['requests']);
        $this->api('PUT', '/api/staff-requests/'.$own['id'].'/decision', ['status' => 'refused', 'answer' => 'Fin d\'année chargée']);
        self::assertResponseIsSuccessful();

        // Bulletin de novembre : 2 jours d'arrêt + 1 absence non justifiée retenus, 3 jours de congé payés
        $slip = $this->api('GET', '/api/payroll/'.$sami.'/payslip?month=2026-11');
        self::assertResponseIsSuccessful();
        self::assertSame(['leave' => 3, 'unpaid' => 0, 'sick' => 2, 'absences' => 1, 'paid' => 23], array_diff_key($slip['days'], ['working' => 0]));
        $expected = TunisianPayroll::fromGross(1_300_000, 3);
        self::assertSame([150_000, 1_150_000, $expected['net']], [$slip['slip']['unpaidDeduction'], $slip['slip']['gross'], $slip['slip']['net']]);
        self::assertSame(['acquired' => 11, 'taken' => 3], array_intersect_key($slip['leaveBalance'], ['acquired' => 0, 'taken' => 0]));
        self::assertStringContainsString('CNSS', implode(' ', $slip['notes']));
        self::assertStringContainsString('20/11', implode(' ', $slip['notes']));

        $this->rawGet('/api/payroll/'.$sami.'/payslip?month=2026-11&format=html');
        $html = (string) $this->client->getResponse()->getContent();
        self::assertStringContainsString('Bulletin de paie', $html);
        self::assertStringContainsString('12345678-01', $html);
        self::assertStringContainsString('1 150,000', $html);

        // Sans salaire dans la fiche, pas de bulletin
        $this->api('GET', '/api/payroll/'.$nadia.'/payslip?month=2026-11');
        self::assertResponseStatusCodeSame(422);
    }
}
