<?php

namespace App\Tests\Functional;

use App\Service\Payroll\TunisianPayroll;

/** Taux de paie saisis par le propriétaire : chacun s'applique à partir de son mois, sans toucher aux mois d'avant. */
final class PayrollRatesTest extends ApiTestCase
{
    protected function setUp(): void
    {
        parent::setUp();
        $this->loginAs($this->createCafe());
    }

    protected function tearDown(): void
    {
        TunisianPayroll::forMonth(null);
        parent::tearDown();
    }

    private function employee(string $name = 'Sami', string $basis = 'gross'): int
    {
        $id = $this->api('POST', '/api/employees', ['name' => $name, 'monthlySalary' => 1_000_000, 'salaryBasis' => $basis, 'hiredOn' => '2025-01-01'])['id'];
        self::assertResponseIsSuccessful();

        return $id;
    }

    private function slip(int $id, string $month): array
    {
        return $this->api('GET', '/api/payroll/'.$id.'/payslip?month='.$month);
    }

    /** @param array<string, mixed> $body */
    private function save(array $body): array
    {
        return $this->api('PUT', '/api/payroll/rates', $body + ['table' => 'cnss', 'confirmed' => true]);
    }

    /** @return list<array<string, mixed>> lignes d'un tableau, de la plus récente à la plus ancienne */
    private function rows(string $table): array
    {
        return array_column($this->api('GET', '/api/payroll/rates')['tables'], 'rows', 'key')[$table];
    }

    /** @return array<string, mixed> */
    private function cnss(string|float $employee, string|float $employer = 16.57): array
    {
        return ['cnssEmployee' => $employee, 'cnssEmployer' => $employer];
    }

    public function testNewRateAppliesFromItsMonthOnly(): void
    {
        $id = $this->employee();
        $before = $this->slip($id, '2026-10');
        self::assertSame(91_800, $before['slip']['cnss']);

        // Sans confirmation : rien n'est enregistré, la réponse dit ce qui change
        $draft = $this->api('PUT', '/api/payroll/rates', ['table' => 'cnss', 'since' => '2026-11', 'rates' => $this->cnss('9,68', '16,57')]);
        self::assertFalse($draft['saved']);
        self::assertSame([['label' => 'CNSS, part salariale', 'before' => '9,18 %', 'after' => '9,68 %']], $draft['changes']);
        self::assertSame(['2025-01'], array_column($this->rows('cnss'), 'since'));
        self::assertSame(91_800, $this->slip($id, '2026-11')['slip']['cnss']);

        self::assertTrue($this->save(['since' => '2026-11', 'label' => 'Décret CNSS', 'rates' => ['cnssEmployee' => '9,68', 'cnssEmployer' => 17.07]])['saved']);
        self::assertSame($before['slip'], $this->slip($id, '2026-10')['slip'], 'Le mois d\'avant ne change pas.');
        $november = $this->slip($id, '2026-11');
        self::assertSame([96_800, 170_700], [$november['slip']['cnss'], $november['slip']['cnssEmployer']]);
        self::assertStringContainsString('Décret CNSS', implode(' ', $november['notes']));
        self::assertSame('9,68 %', array_column($november['lines'], null, 'code')['cnss']['employeeRateLabel']);

        // Chaque tableau a ses propres dates : la CSS à 1 % de janvier 2027 n'efface pas le taux CNSS saisi
        self::assertEquals([['2026-11', [9.68, 17.07], true, 'Décret CNSS'], ['2025-01', [9.18, 16.57], false, 'Barème Mhasbi']],
            array_map(static fn (array $r) => [$r['since'], $r['values'], $r['custom'], $r['label']], $this->rows('cnss')));
        self::assertEquals([['2027-01', [1, 5000]], ['2025-01', [0.5, 5000]]], array_map(static fn (array $r) => [$r['since'], $r['values']], $this->rows('css')));
        self::assertEquals(96_800, $this->slip($id, '2027-01')['slip']['cnss']);

        $note = implode(' ', $this->api('GET', '/api/payroll/declarations/cnss?year=2026&quarter=4')['notes']);
        self::assertStringContainsString('octobre 2026 : 9,18 % salarié', $note);
        self::assertStringContainsString('novembre 2026 : 9,68 % salarié, 17,07 % employeur', $note);

        // Modifier puis retirer : on revient au barème intégré
        $this->save(['since' => '2026-12', 'replaces' => '2026-11', 'rates' => $this->cnss(9.68)]);
        self::assertSame(91_800, $this->slip($id, '2026-11')['slip']['cnss']);
        self::assertSame(96_800, $this->slip($id, '2026-12')['slip']['cnss']);
        $this->api('DELETE', '/api/payroll/rates/cnss/2026-12');
        self::assertSame(91_800, $this->slip($id, '2026-12')['slip']['cnss']);
        self::assertSame(['2025-01'], array_column($this->rows('cnss'), 'since'));
    }

    public function testBracketsSmigAndNetSalary(): void
    {
        $id = $this->employee('Yasmine', 'net');
        $before = $this->slip($id, '2026-12')['slip'];
        $this->save(['table' => 'smig', 'since' => '2026-12', 'rates' => ['smig48' => '600', 'smig40' => '471,920']]);
        $this->save(['table' => 'tfp', 'since' => '2026-12', 'rates' => ['tfp' => 1]]);
        $this->save(['table' => 'foprolos', 'since' => '2026-12', 'rates' => ['foprolos' => '0,5']]);
        $this->save(['table' => 'irpp', 'since' => '2026-12', 'brackets' => [['to' => 6000, 'rate' => 0], ['to' => '20 000', 'rate' => '20'], ['to' => null, 'rate' => 35]]]);
        self::assertResponseIsSuccessful();
        $slip = $this->slip($id, '2026-12');
        self::assertEqualsWithDelta(1_000_000, $slip['slip']['net'], 1, 'Le net convenu est gardé.');
        self::assertNotSame($before['gross'], $slip['slip']['gross']);
        self::assertSame((int) round($slip['slip']['gross'] * 0.005), $slip['slip']['foprolos']);
        self::assertSame((int) round(($slip['slip']['annualBase'] - 6_000_000) * 0.2 / 12), $slip['slip']['irpp']);
        self::assertSame(600_000, $slip['smig']);
        self::assertSame([6000, 20000, null], array_column($this->rows('irpp')[0]['brackets'], 'to'));
        self::assertSame(['2027-01', '2026-12', '2026-01', '2025-01'], array_column($this->rows('smig'), 'since'));

        // Retirer un tableau laisse les autres taux du même mois
        $this->api('DELETE', '/api/payroll/rates/tfp/2026-12');
        self::assertResponseIsSuccessful();
        self::assertSame([['2025-01'], ['2026-12', '2025-01']], [array_column($this->rows('tfp'), 'since'), array_column($this->rows('foprolos'), 'since')]);
        self::assertNotSame(600_000, $this->slip($id, '2026-11')['smig']);
    }

    public function testClosedMonthsNeverChange(): void
    {
        $id = $this->employee();
        $this->validatePayroll('2026-10');
        $this->api('POST', '/api/payroll/close', ['month' => '2026-10']);
        self::assertResponseIsSuccessful();
        $closed = $this->slip($id, '2026-10');

        $this->save(['since' => '2026-10', 'rates' => $this->cnss(12)]);
        self::assertResponseStatusCodeSame(422);
        $this->save(['since' => '2025-06', 'rates' => $this->cnss(12)]);
        self::assertResponseStatusCodeSame(422);
        $this->save(['since' => '2026-11', 'rates' => $this->cnss(12)]);
        self::assertResponseIsSuccessful();
        $this->save(['since' => '2026-09', 'replaces' => '2026-11', 'rates' => $this->cnss(12)]);
        self::assertResponseStatusCodeSame(422);
        self::assertSame($closed, $this->slip($id, '2026-10'));
        self::assertSame('2026-10', $this->api('GET', '/api/payroll/rates')['closedUntil']);
    }

    public function testMistakesAreRefused(): void
    {
        $brackets = static fn (array ...$rows) => ['table' => 'irpp', 'since' => '2027-02', 'brackets' => $rows];
        foreach ([
            ['since' => '2027-02', 'rates' => $this->cnss('91,8')],
            ['since' => '2027-02', 'rates' => $this->cnss('')],
            ['since' => '2027-02', 'table' => 'tfp', 'rates' => ['tfp' => 'deux']],
            ['since' => '2027-02', 'rates' => $this->cnss('9,18')],
            ['since' => '2024-12', 'rates' => $this->cnss(9)],
            ['since' => '2040-01', 'rates' => $this->cnss(9)],
            ['since' => 'demain', 'rates' => $this->cnss(9)],
            $brackets(['to' => 5000, 'rate' => 0], ['to' => 4000, 'rate' => 10], ['to' => null, 'rate' => 20]),
            $brackets(['to' => 5000, 'rate' => 20], ['to' => null, 'rate' => 10]),
            $brackets(['to' => 5000, 'rate' => 0], ['to' => null, 'rate' => 90]),
            ['table' => 'irpp', 'since' => '2027-02', 'brackets' => []],
            ['table' => 'autre', 'since' => '2027-02', 'rates' => $this->cnss(9)],
            ['since' => '2027-02', 'rates' => ['cnssEmployee' => 9]],
        ] as $body) {
            $this->save($body);
            self::assertResponseStatusCodeSame(422, json_encode($body));
        }
        $this->save(['since' => '2027-02', 'rates' => $this->cnss(9)]);
        $this->save(['since' => '2027-02', 'rates' => $this->cnss(10)]);
        self::assertResponseStatusCodeSame(422, 'Une seule saisie par tableau et par mois.');
    }

    /** Les saisies faites d'un bloc par la première version de la page se séparent en tableaux. */
    public function testOldEntriesAreSplitByTable(): void
    {
        $owner = $this->createCafe(email: 'ancien@example.test');
        $owner->getCafe()->setPayrollRates([['since' => '2026-11', 'label' => 'Décret', 'rates' => ['cnssEmployee' => 0.0968, 'tfp' => 0.01], 'savedAt' => '2026-12-26T14:40:00+00:00', 'savedBy' => null]]);
        self::getContainer()->get(\Doctrine\ORM\EntityManagerInterface::class)->flush();
        $this->loginAs($owner);
        self::assertSame([['2026-11', '2025-01'], ['2026-11', '2025-01']], [array_column($this->rows('cnss'), 'since'), array_column($this->rows('tfp'), 'since')]);
        $this->api('DELETE', '/api/payroll/rates/cnss/2026-11');
        self::assertSame([['2025-01'], ['2026-11', '2025-01']], [array_column($this->rows('cnss'), 'since'), array_column($this->rows('tfp'), 'since')]);
    }
}
