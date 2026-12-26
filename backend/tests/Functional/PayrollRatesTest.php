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
        return $this->api('PUT', '/api/payroll/rates', $body + ['confirmed' => true]);
    }

    public function testNewRateAppliesFromItsMonthOnly(): void
    {
        $id = $this->employee();
        $before = $this->slip($id, '2026-10');
        self::assertSame(91_800, $before['slip']['cnss']);

        // Sans confirmation : rien n'est enregistré, la réponse dit ce qui change
        $draft = $this->api('PUT', '/api/payroll/rates', ['since' => '2026-11', 'rates' => ['cnssEmployee' => '9,68', 'cnssEmployer' => '16,57']]);
        self::assertFalse($draft['saved']);
        self::assertSame([['label' => 'CNSS, part salariale', 'before' => '9,18 %', 'after' => '9,68 %']], $draft['changes']);
        self::assertSame([], $this->api('GET', '/api/payroll/rates')['entries']);
        self::assertSame(91_800, $this->slip($id, '2026-11')['slip']['cnss']);

        self::assertTrue($this->save(['since' => '2026-11', 'label' => 'Décret CNSS', 'rates' => ['cnssEmployee' => '9,68', 'cnssEmployer' => 17.07]])['saved']);
        self::assertSame($before['slip'], $this->slip($id, '2026-10')['slip'], 'Le mois d\'avant ne change pas.');
        $november = $this->slip($id, '2026-11');
        self::assertSame([96_800, 170_700], [$november['slip']['cnss'], $november['slip']['cnssEmployer']]);
        self::assertStringContainsString('Décret CNSS', implode(' ', $november['notes']));
        self::assertSame('9,68 %', array_column($november['lines'], null, 'code')['cnss']['employeeRateLabel']);

        // Janvier 2027 : la CSS à 1 % intégrée à Mhasbi s'applique, le taux CNSS saisi reste
        $january = $this->api('GET', '/api/payroll/rates?month=2027-01');
        $values = array_column($january['rates'], 'value', 'key');
        self::assertEquals([9.68, 17.07, 1], [$values['cnssEmployee'], $values['cnssEmployer'], $values['cssRate']]);
        self::assertSame('2026-11', array_column($january['rates'], 'customSince', 'key')['cnssEmployee']);
        self::assertNull(array_column($january['rates'], 'customSince', 'key')['cssRate']);

        $note = implode(' ', $this->api('GET', '/api/payroll/declarations/cnss?year=2026&quarter=4')['notes']);
        self::assertStringContainsString('octobre 2026 : 9,18 % salarié', $note);
        self::assertStringContainsString('novembre 2026 : 9,68 % salarié, 17,07 % employeur', $note);

        // Modifier puis retirer : on revient au barème intégré
        $this->save(['since' => '2026-12', 'replaces' => '2026-11', 'rates' => ['cnssEmployee' => 9.68]]);
        self::assertSame(91_800, $this->slip($id, '2026-11')['slip']['cnss']);
        self::assertSame(96_800, $this->slip($id, '2026-12')['slip']['cnss']);
        $this->api('DELETE', '/api/payroll/rates/2026-12');
        self::assertSame(91_800, $this->slip($id, '2026-12')['slip']['cnss']);
        self::assertSame([], $this->api('GET', '/api/payroll/rates')['entries']);
    }

    public function testBracketsSmigAndNetSalary(): void
    {
        $id = $this->employee('Yasmine', 'net');
        $before = $this->slip($id, '2026-12')['slip'];
        $this->save(['since' => '2026-12', 'rates' => ['smig48' => '600', 'tfp' => 1, 'foprolos' => '0,5'],
            'brackets' => [['to' => 6000, 'rate' => 0], ['to' => '20 000', 'rate' => '20'], ['to' => null, 'rate' => 35]]]);
        self::assertResponseIsSuccessful();
        $slip = $this->slip($id, '2026-12');
        self::assertEqualsWithDelta(1_000_000, $slip['slip']['net'], 1, 'Le net convenu est gardé.');
        self::assertNotSame($before['gross'], $slip['slip']['gross']);
        self::assertSame((int) round($slip['slip']['gross'] * 0.005), $slip['slip']['foprolos']);
        self::assertSame((int) round(($slip['slip']['annualBase'] - 6_000_000) * 0.2 / 12), $slip['slip']['irpp']);
        self::assertSame(600_000, $slip['smig']);
        self::assertSame([6000, 20000, null], array_column($this->api('GET', '/api/payroll/rates?month=2026-12')['brackets'], 'to'));
        self::assertNotSame(600_000, $this->slip($id, '2026-11')['smig']);
    }

    public function testClosedMonthsNeverChange(): void
    {
        $id = $this->employee();
        $this->validatePayroll('2026-10');
        $this->api('POST', '/api/payroll/close', ['month' => '2026-10']);
        self::assertResponseIsSuccessful();
        $closed = $this->slip($id, '2026-10');

        $this->save(['since' => '2026-10', 'rates' => ['cnssEmployee' => 12]]);
        self::assertResponseStatusCodeSame(422);
        $this->save(['since' => '2025-06', 'rates' => ['cnssEmployee' => 12]]);
        self::assertResponseStatusCodeSame(422);
        $this->save(['since' => '2026-11', 'rates' => ['cnssEmployee' => 12]]);
        self::assertResponseIsSuccessful();
        $this->save(['since' => '2026-09', 'replaces' => '2026-11', 'rates' => ['cnssEmployee' => 12]]);
        self::assertResponseStatusCodeSame(422);
        self::assertSame($closed, $this->slip($id, '2026-10'));
        self::assertSame('2026-10', $this->api('GET', '/api/payroll/rates')['closedUntil']);
    }

    public function testMistakesAreRefused(): void
    {
        $brackets = static fn (array ...$rows) => ['since' => '2027-02', 'rates' => [], 'brackets' => $rows];
        foreach ([
            ['since' => '2027-02', 'rates' => ['cnssEmployee' => '91,8']],
            ['since' => '2027-02', 'rates' => ['cnssEmployee' => '']],
            ['since' => '2027-02', 'rates' => ['tfp' => 'deux']],
            ['since' => '2027-02', 'rates' => ['cnssEmployee' => '9,18']],
            ['since' => '2024-12', 'rates' => ['cnssEmployee' => 9]],
            ['since' => '2040-01', 'rates' => ['cnssEmployee' => 9]],
            ['since' => 'demain', 'rates' => ['cnssEmployee' => 9]],
            $brackets(['to' => 5000, 'rate' => 0], ['to' => 4000, 'rate' => 10], ['to' => null, 'rate' => 20]),
            $brackets(['to' => 5000, 'rate' => 20], ['to' => null, 'rate' => 10]),
            $brackets(['to' => 5000, 'rate' => 0], ['to' => null, 'rate' => 90]),
            ['since' => '2027-02', 'rates' => [], 'brackets' => []],
        ] as $body) {
            $this->save($body);
            self::assertResponseStatusCodeSame(422, json_encode($body));
        }
        $this->save(['since' => '2027-02', 'rates' => ['cnssEmployee' => 9]]);
        $this->save(['since' => '2027-02', 'rates' => ['cnssEmployee' => 10]]);
        self::assertResponseStatusCodeSame(422, 'Un seul jeu de taux par mois.');
    }
}
