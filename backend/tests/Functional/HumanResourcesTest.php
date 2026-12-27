<?php

namespace App\Tests\Functional;

/** Ressources humaines : fiche salarié, primes, heures sup, coordonnées employeur, attestation. */
final class HumanResourcesTest extends ApiTestCase
{
    public function testPrimesOvertimeAndEmployerDetails(): void
    {
        $this->loginAs($this->createCafe());
        $sami = $this->api('POST', '/api/employees', ['name' => 'Sami', 'monthlySalary' => 900_000, 'hiredOn' => '2026-03-01', 'weeklyHours' => 48])['id'];

        // Sans éléments variables : brut = salaire de base reconstitué
        $plain = $this->api('GET', '/api/payroll/'.$sami.'/payslip?month=2026-11');
        self::assertSame(0, $plain['slip']['extrasTotal']);
        self::assertContains('Complétez l\'adresse de l\'établissement et le n° CNSS employeur (Salariés et contrats › Informations employeur) pour qu\'ils figurent sur le bulletin.', $plain['notes']);

        // Contrat et primes fixes, puis heures sup et prime du mois
        $this->api('PUT', '/api/payroll/'.$sami.'/details', ['category' => 'Serveur – catégorie 3', 'contractType' => 'cdd', 'contractEnd' => '2027-02-28', 'transportAllowance' => 36.112, 'attendanceBonus' => 2.08]);
        self::assertResponseIsSuccessful();
        $extra = $this->api('PUT', '/api/payroll/'.$sami.'/extras', ['month' => '2026-11', 'overtimeHours' => 4.5, 'bonus' => 50, 'bonusLabel' => 'Prime de l\'Aïd']);
        self::assertSame([270, 50_000, 'Prime de l\'Aïd'], [$extra['overtimeMinutes'], $extra['bonus'], $extra['bonusLabel']]);

        $slip = $this->api('GET', '/api/payroll/'.$sami.'/payslip?month=2026-11');
        $codes = array_column($slip['lines'], 'employee', 'code');
        self::assertSame(36_112, $codes['transport']);
        self::assertSame(2_080, $codes['presence']);
        self::assertSame(50_000, $codes['bonus']);
        self::assertGreaterThan(0, $codes['overtime']);
        self::assertSame($slip['slip']['extrasTotal'], 36_112 + 2_080 + 50_000 + $codes['overtime']);
        self::assertSame($plain['slip']['gross'] + $slip['slip']['extrasTotal'], $slip['slip']['gross']);
        self::assertGreaterThan($plain['slip']['net'], $slip['slip']['net']);
        self::assertSame(['Serveur – catégorie 3', 'CDD', '2027-02-28'], [$slip['employee']['category'], $slip['employee']['contractLabel'], $slip['employee']['contractEnd']]);
        // Heures sup au taux horaire majoré de 75 % (régime 48 h)
        $hourly = $plain['slip']['baseGross'] / (48 * 52 / 12);
        self::assertSame((int) round($hourly * 1.75 * 4.5), $codes['overtime']);

        // Coordonnées employeur et taux accident du travail propre au café
        $employer = $this->api('PUT', '/api/payroll/employer', ['address' => '12 rue de Marseille, Tunis', 'employerCnss' => '123456-78', 'workAccidentRate' => 1.2]);
        self::assertSame(['12 rue de Marseille, Tunis', '123456-78', 1.2], [$employer['address'], $employer['employerCnss'], $employer['workAccidentRate']]);
        $this->api('PUT', '/api/payroll/employer', ['workAccidentRate' => 25]);
        self::assertResponseStatusCodeSame(422);
        $slip = $this->api('GET', '/api/payroll/'.$sami.'/payslip?month=2026-11');
        self::assertSame((int) round($slip['slip']['gross'] * 0.012), $slip['slip']['workAccident']);
        self::assertSame('123456-78', $slip['cafe']['employerCnss']);
        $this->rawGet('/api/payroll/'.$sami.'/payslip?month=2026-11&format=html');
        self::assertStringContainsString('<td>N° CNSS employeur</td><td>123456-78</td>', (string) $this->client->getResponse()->getContent());
        self::assertStringContainsString('Heures supplémentaires', (string) $this->client->getResponse()->getContent());

        // Salaire sous le SMIG : alerte sur le bulletin
        $low = $this->api('POST', '/api/employees', ['name' => 'Ali', 'monthlySalary' => 300_000, 'weeklyHours' => 48])['id'];
        $lowSlip = $this->api('GET', '/api/payroll/'.$low.'/payslip?month=2026-11');
        self::assertNotEmpty(array_filter($lowSlip['notes'], static fn (string $n) => str_contains($n, 'SMIG')));

        // Fiche RH : 12 mois (depuis l'embauche), congés, demandes, totaux de l'année
        $hr = $this->api('GET', '/api/payroll/'.$sami.'/hr?month=2026-12');
        self::assertCount(10, $hr['months']);
        self::assertSame(['2026-12', '2026-03'], [$hr['months'][0]['month'], $hr['months'][9]['month']]);
        self::assertSame($slip['slip']['net'], $hr['months'][1]['net']);
        self::assertSame([2026, true], [$hr['yearTotals']['year'], $hr['yearTotals']['net'] > 0]);
        self::assertSame(['cdd', 36_112, 2_080], [$hr['employee']['contractType'], $hr['employee']['transportAllowance'], $hr['employee']['attendanceBonus']]);
        self::assertCount(5, $hr['contracts']);

        // Attestation de travail à imprimer
        $this->rawGet('/api/payroll/'.$sami.'/certificate');
        self::assertResponseIsSuccessful();
        $html = (string) $this->client->getResponse()->getContent();
        self::assertStringContainsString('Attestation de travail', $html);
        self::assertStringContainsString('Serveur – catégorie 3', $html);
        self::assertStringContainsString('01/03/2026', $html);
    }

    public function testContractAlertAndExtension(): void
    {
        $owner = $this->createCafe();
        $this->loginAs($owner);
        $today = new \DateTimeImmutable('today');
        $karim = $this->api('POST', '/api/employees', ['name' => 'Karim', 'weeklyHours' => 40])['id'];

        // Le contrat rempli depuis le formulaire : document en arabe, fiche du salarié mise à jour
        $start = $today->modify('-2 months -20 days');
        $end = $start->modify('+3 months -1 day');
        $form = [
            'contractType' => 'cdd', 'startDate' => $start->format('Y-m-d'), 'endDate' => $end->format('Y-m-d'),
            'employerName' => 'Propriétaire Test', 'employerCin' => '00000000', 'employeeName' => 'كريم التجربة', 'employeeNationality' => 'تونسي',
            'job' => 'نادل', 'duties' => 'تقديم المشروبات', 'weeklyHours' => 40, 'salary' => 448.285, 'cafeCategory' => '1',
            'cddReason' => 'seasonal', 'employeeCategory' => '3', 'trialMonths' => 1,
        ];
        // Contrat mal rempli : motif du CDD manquant, essai trop long, salaire sous le SMIG
        $refused = $this->api('POST', '/api/payroll/'.$karim.'/contract', ['cddReason' => null, 'trialMonths' => 7, 'salary' => 348.285] + $form);
        self::assertResponseStatusCodeSame(422);
        $text = json_encode($refused, \JSON_UNESCAPED_UNICODE);
        foreach (['motif du CDD', '6 mois au plus', 'sous le SMIG'] as $expected) {
            self::assertStringContainsString($expected, $text);
        }
        $this->client->request('POST', '/api/payroll/'.$karim.'/contract', server: $this->headers(['CONTENT_TYPE' => 'application/json']), content: json_encode($form));
        self::assertResponseIsSuccessful();
        $html = (string) $this->client->getResponse()->getContent();
        self::assertStringContainsString('عـقـد شـغـل محدد المدة', $html);
        self::assertStringContainsString('أربعمائة وثمانية وأربعون دينارا و 285 مليما', $html);
        self::assertStringContainsString('بسبب القيام بأشغال موسمية', $html);
        self::assertStringContainsString('(صنف 3)', $html);
        self::assertStringContainsString('لمدة ثلاثة (03) أشهر', $html);
        self::assertStringContainsString('00000000', $html);

        // Nom du salarié écrit en français : le même contrat, en français
        $this->client->request('POST', '/api/payroll/'.$karim.'/contract', server: $this->headers(['CONTENT_TYPE' => 'application/json']),
            content: json_encode(['employeeName' => 'Karim Test', 'employeeNationality' => 'tunisienne', 'job' => 'serveur', 'duties' => null] + $form));
        self::assertResponseIsSuccessful();
        $fr = (string) $this->client->getResponse()->getContent();
        self::assertStringContainsString('Contrat de travail à durée déterminée', $fr);
        self::assertStringContainsString('quatre cent quarante-huit dinars et 285 millimes', $fr);
        self::assertStringContainsString('travail saisonnier', $fr);
        self::assertStringContainsString('trois (03) mois', $fr);
        self::assertStringContainsString('en qualité de serveur (catégorie 3)', $fr);
        self::assertStringNotContainsString('الفصل', $fr);

        // Le numéro de carte d'identité n'est pas enregistré ; la fin du contrat l'est
        $hr = $this->api('GET', '/api/payroll/'.$karim.'/hr');
        self::assertSame(['cdd', $end->format('Y-m-d'), 448_285, true], [$hr['employee']['contractType'], $hr['employee']['contractEnd'], $hr['employee']['monthlySalary'], $hr['contractEndsSoon']]);
        self::assertStringNotContainsString('00000000', (string) json_encode($hr));

        // Les deux contrats sont gardés dans le dossier, le plus récent en cours ; le numéro de carte n'est pas gardé
        $list = $this->api('GET', '/api/payroll/contracts?employeeId='.$karim)['contracts'];
        self::assertSame([['current', 'fr', 'serveur'], ['replaced', 'ar', 'نادل']], array_map(static fn ($c) => [$c['status'], $c['language'], $c['job']], $list));
        self::assertSame([$karim, 'cdd', $end->format('Y-m-d'), 448_285], [$list[0]['employeeId'], $list[0]['type'], $list[0]['endDate'], $list[0]['salary']]);
        self::assertCount(2, $this->api('GET', '/api/payroll/contracts')['contracts']);
        self::assertStringNotContainsString('00000000', (string) json_encode($this->api('GET', '/api/payroll/contracts')));
        // Réimpression : le même contrat, sans le numéro de carte d'identité
        $this->rawGet('/api/payroll/contracts/'.$list[1]['id'].'/document');
        $copy = (string) $this->client->getResponse()->getContent();
        self::assertStringContainsString('عـقـد شـغـل محدد المدة', $copy);
        self::assertStringContainsString('أربعمائة وثمانية وأربعون دينارا و 285 مليما', $copy);
        self::assertStringNotContainsString('00000000', $copy);
        $this->rawGet('/api/payroll/contracts/'.$list[0]['id'].'/document');
        self::assertStringContainsString('en qualité de serveur (catégorie 3)', (string) $this->client->getResponse()->getContent());

        // Alerte au propriétaire
        $alerts = $this->api('GET', '/api/alerts')['contractsEnding'];
        self::assertSame([$karim, 'Karim'], [$alerts[0]['employeeId'], $alerts[0]['name']]);
        self::assertSame((int) $today->diff($end)->format('%r%a'), $alerts[0]['daysLeft']);

        // Prolongation de 3 mois : la nouvelle fin suit l'ancienne, l'alerte disparaît
        $extended = $this->api('POST', '/api/payroll/'.$karim.'/extend', ['months' => 3]);
        self::assertSame($end->modify('+1 day')->modify('+3 months')->modify('-1 day')->format('Y-m-d'), $extended['contractEnd']);
        self::assertSame([], $this->api('GET', '/api/alerts')['contractsEnding']);

        // CDD sans date de fin : refusé
        $this->api('POST', '/api/payroll/'.$karim.'/contract', ['contractType' => 'cdd', 'startDate' => $start->format('Y-m-d'), 'employerName' => 'A', 'employeeName' => 'B', 'salary' => 500]);
        self::assertResponseStatusCodeSame(422);
    }
}
