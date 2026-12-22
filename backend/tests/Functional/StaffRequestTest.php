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
        // Congé acquis à la fin de chaque mois : décembre compte une fois fini
        $months = (int) date('n') - ((int) date('j') === (int) date('t') ? 0 : 1);
        self::assertSame(['year' => 2026, 'acquired' => $months, 'months' => $months, 'seniority' => 0, 'carried' => 0, 'taken' => 0, 'pending' => 3, 'remaining' => $months], $mine['balance']);
        $this->api('PUT', '/api/staff-requests/'.$sick['id'].'/decision', ['status' => 'approved']);
        self::assertResponseStatusCodeSame(422);
        $this->api('PUT', '/api/staff-requests/'.$sick['id'].'/review', ['opinion' => 'approved']);
        self::assertResponseStatusCodeSame(422);
        self::assertSame([true, false], [$sick['awaitsReview'], $sick['canReview']]);
        // L'employé ne voit pas la paie
        $this->api('GET', '/api/payroll/'.$sami.'/payslip?month=2026-11');
        self::assertResponseStatusCodeSame(403);
        // Une demande annulée tant qu'elle attend
        $unpaid = $this->api('POST', '/api/staff-requests', ['kind' => 'unpaid', 'startDate' => '2026-12-28']);
        $this->api('DELETE', '/api/staff-requests/'.$unpaid['id']);
        self::assertResponseStatusCodeSame(204);

        // Le gérant voit les demandes de l'employé et l'arrêt joint : il donne son avis, mais ne valide pas
        $this->signIn('nadia@example.test', $managerPassword);
        $list = $this->api('GET', '/api/staff-requests?status=pending');
        self::assertSame([2, 2, true, true], [$list['toDecide'], \count($list['requests']), $list['canRequest'], $list['hasManager']]);
        self::assertSame(2, $this->api('GET', '/api/alerts')['staffRequests']);
        self::assertSame([true, true, false], [$list['requests'][0]['canReview'], $list['requests'][0]['nextStep'], $list['requests'][0]['canDecide']]);
        $this->api('PUT', '/api/staff-requests/'.$sick['id'].'/review', ['opinion' => 'maybe']);
        self::assertResponseStatusCodeSame(422);
        $reviewed = $this->api('PUT', '/api/staff-requests/'.$sick['id'].'/review', ['opinion' => 'approved', 'note' => 'Certificat reçu']);
        self::assertSame(['approved', 'Avis favorable', 'Nadia', 'Certificat reçu', false, 'pending'], [$reviewed['review'], $reviewed['reviewLabel'], $reviewed['reviewedBy'], $reviewed['reviewNote'], $reviewed['awaitsReview'], $reviewed['status']]);
        $this->api('PUT', '/api/staff-requests/'.$leave['id'].'/review', ['opinion' => 'refused', 'note' => 'Semaine chargée']);
        self::assertResponseIsSuccessful();
        self::assertSame(0, $this->api('GET', '/api/staff-requests')['toDecide']);
        $this->rawGet('/api/staff-requests/'.$sick['id'].'/files/1');
        self::assertResponseIsSuccessful();
        self::assertSame('image/png', $this->client->getResponse()->headers->get('Content-Type'));
        $refused = $this->api('PUT', '/api/staff-requests/'.$sick['id'].'/decision', ['status' => 'approved']);
        self::assertResponseStatusCodeSame(422);
        self::assertStringContainsString('propriétaire', $refused['errors'][0]);
        // Le gérant envoie son congé, et saisit pour Sami une absence reçue sur papier : tout attend le propriétaire
        $own = $this->api('POST', '/api/staff-requests', ['kind' => 'leave', 'startDate' => '2026-12-29']);
        self::assertFalse($own['canDecide']);
        $paper = $this->api('POST', '/api/staff-requests', ['kind' => 'unpaid', 'startDate' => '2026-12-14', 'employeeId' => $sami]);
        self::assertSame(['pending', 'Sami', 'approved', false], [$paper['status'], $paper['person'], $paper['review'], $paper['canReview']]);
        $this->api('PUT', '/api/staff-requests/'.$own['id'].'/review', ['opinion' => 'approved']);
        self::assertResponseStatusCodeSame(422);

        // Le propriétaire ne fait pas de demande ; il voit tout et valide
        $this->loginAs($owner);
        $this->api('POST', '/api/staff-requests', ['kind' => 'leave', 'startDate' => '2026-12-30']);
        self::assertResponseStatusCodeSame(422);
        $all = $this->api('GET', '/api/staff-requests');
        self::assertSame([4, false], [$all['toDecide'], $all['canRequest']]);
        $byId = array_column($all['requests'], null, 'id');
        self::assertSame(['Avis défavorable', 'Semaine chargée', true], [$byId[$leave['id']]['reviewLabel'], $byId[$leave['id']]['reviewNote'], $byId[$leave['id']]['canDecide']]);
        self::assertSame(4, $this->api('GET', '/api/alerts')['staffRequests']);
        $decided = $this->api('PUT', '/api/staff-requests/'.$sick['id'].'/decision', ['status' => 'approved', 'answer' => 'Bon rétablissement']);
        self::assertSame(['approved', $owner->getDisplayName(), true], [$decided['status'], $decided['decidedBy'], $decided['canReopen']]);
        // Acquis à la date du congé (fin novembre : 11 jours), moins les 4 jours acceptés
        $approvedLeave = $this->api('PUT', '/api/staff-requests/'.$leave['id'].'/decision', ['status' => 'approved']);
        self::assertSame(['approved', 7], [$approvedLeave['status'], $approvedLeave['balance']['remaining']]);
        $this->api('PUT', '/api/staff-requests/'.$own['id'].'/decision', ['status' => 'refused', 'answer' => 'Fin d\'année chargée']);
        self::assertResponseIsSuccessful();
        // Une réponse donnée ne se change pas directement…
        $this->api('PUT', '/api/staff-requests/'.$paper['id'].'/decision', ['status' => 'refused']);
        $this->api('PUT', '/api/staff-requests/'.$paper['id'].'/decision', ['status' => 'approved']);
        self::assertResponseStatusCodeSame(422);
        // … mais le propriétaire revient en arrière : la demande attend de nouveau, puis il change d'avis
        $back = $this->api('PUT', '/api/staff-requests/'.$paper['id'].'/reopen');
        self::assertSame(['pending', null, null, true, false], [$back['status'], $back['decidedBy'], $back['answer'], $back['canDecide'], $back['canReopen']]);
        $this->api('PUT', '/api/staff-requests/'.$paper['id'].'/reopen');
        self::assertResponseStatusCodeSame(422);
        $this->api('PUT', '/api/staff-requests/'.$paper['id'].'/decision', ['status' => 'refused']);

        // Bulletin de novembre : 2 jours d'arrêt + 1 absence non justifiée retenus, 3 jours de congé payés
        $slip = $this->api('GET', '/api/payroll/'.$sami.'/payslip?month=2026-11');
        self::assertResponseIsSuccessful();
        self::assertSame(['leave' => 3, 'unpaid' => 0, 'sick' => 2, 'absences' => 1, 'paid' => 23], array_diff_key($slip['days'], ['working' => 0, 'byDay' => null]));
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

        // Calcul de la paie du mois pour l'équipe : le net du bulletin devient le salaire du mois
        $run = $this->api('POST', '/api/payroll/compute', ['month' => '2026-11']);
        self::assertResponseIsSuccessful();
        $samiRow = array_values(array_filter($run['employees'], static fn ($e) => $e['employeeId'] === $sami))[0];
        self::assertSame([$slip['slip']['net'], 3, true], [$samiRow['net'], $samiRow['unpaidDays'], $samiRow['saved']]);
        self::assertContains('Nadia', array_column($run['missing'], 'name'));
        $month = $this->api('GET', '/api/payroll?month=2026-11');
        $row = array_values(array_filter($month['employees'], static fn ($e) => $e['employeeId'] === $sami))[0];
        self::assertSame([$slip['slip']['net'], true], [$row['salary'], $row['confirmed']]);
        $this->api('POST', '/api/payroll/compute', ['month' => 'novembre']);
        self::assertResponseStatusCodeSame(422);

        // Sans salaire dans la fiche, pas de bulletin
        $this->api('GET', '/api/payroll/'.$nadia.'/payslip?month=2026-11');
        self::assertResponseStatusCodeSame(422);
    }
}
