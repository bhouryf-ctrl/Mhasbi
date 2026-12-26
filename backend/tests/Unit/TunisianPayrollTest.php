<?php

namespace App\Tests\Unit;

use App\Service\Payroll\TunisianPayroll;
use PHPUnit\Framework\TestCase;

/**
 * Bulletin tunisien, calculé à la main :
 * brut 1 000 DT → CNSS 91,800 ; imposable 908,200 ; annuel 10 898,400 − 10 % frais pro = 9 808,560 ;
 * IRPP (9 808,560 − 5 000) × 15 % = 721,284 / an → 60,107 ; CSS 0,5 % de 4 808,560 = 24,043 / an → 2,004.
 */
final class TunisianPayrollTest extends TestCase
{
    protected function setUp(): void
    {
        // Montants attendus écrits avec les taux de 2026
        TunisianPayroll::forMonth('2026-12');
    }

    protected function tearDown(): void
    {
        TunisianPayroll::forMonth(null);
    }

    public function testTheSolidarityContributionGoesBackToOnePercentInJanuary2027(): void
    {
        $december = TunisianPayroll::fromGross(1_000_000);
        TunisianPayroll::forMonth('2027-01');
        $january = TunisianPayroll::fromGross(1_000_000);

        self::assertSame([2_004, 4_007], [$december['css'], $january['css']]);
        self::assertSame(['2025-01', '2027-01'], [$december['ratesSince'], $january['ratesSince']]);
        // Rien d'autre ne change : le net baisse de la CSS en plus
        self::assertSame([$december['cnss'], $december['irpp'], $december['employerCost']], [$january['cnss'], $january['irpp'], $january['employerCost']]);
        self::assertSame($december['net'] - 2_003, $january['net']);

        // Un bulletin de 2026 refait après le changement garde les taux de 2026, et sous le seuil rien n'est dû
        TunisianPayroll::forMonth('2026-12');
        self::assertSame($december, TunisianPayroll::fromGross(1_000_000));
        TunisianPayroll::forMonth('2027-01');
        self::assertSame(0, TunisianPayroll::fromGross(400_000)['css']);
    }

    public function testThousandDinarsGross(): void
    {
        $s = TunisianPayroll::fromGross(1_000_000);
        self::assertSame([1_000_000, 91_800, 908_200, 9_808_560, 60_107, 2_004, 846_089],
            [$s['gross'], $s['cnss'], $s['taxable'], $s['annualBase'], $s['irpp'], $s['css'], $s['net']]);
        self::assertSame([165_700, 5_000, 20_000, 10_000, 1_200_700], [$s['cnssEmployer'], $s['workAccident'], $s['tfp'], $s['foprolos'], $s['employerCost']]);
    }

    public function testFamilyDeductionsLowerTheTax(): void
    {
        // Chef de famille (300 DT) et 2 enfants (2 × 100 DT) : base 9 308,560
        $s = TunisianPayroll::fromGross(1_000_000, 0, true, 2);
        self::assertSame([500_000, 53_857, 1_795, 852_548], [$s['familyDeductions'], $s['irpp'], $s['css'], $s['net']]);
        // Au-delà de 4 enfants, plus de déduction
        self::assertSame(700_000, TunisianPayroll::fromGross(1_000_000, 0, true, 6)['familyDeductions']);
    }

    public function testUnpaidDaysAreTakenFromTheGross(): void
    {
        // 1 300 DT, 2 jours d'arrêt maladie : 1 300 / 26 × 2 = 100 DT retenus, brut 1 200 DT ; IRPP sur deux tranches
        $s = TunisianPayroll::fromGross(1_300_000, 2);
        self::assertSame([50_000, 100_000, 1_200_000, 110_160, 11_770_272, 99_381, 2_821, 987_638],
            [$s['dayRate'], $s['unpaidDeduction'], $s['gross'], $s['cnss'], $s['annualBase'], $s['irpp'], $s['css'], $s['net']]);
        // Jamais plus que le mois entier
        self::assertSame(0, TunisianPayroll::fromGross(1_300_000, 40)['gross']);
    }

    public function testNetSalaryFindsItsGross(): void
    {
        self::assertSame(1_000_000, TunisianPayroll::grossForNet(846_089));
        // Un net quelconque : le brut retrouvé redonne ce net, à un millime près
        $gross = TunisianPayroll::grossForNet(700_000, true, 1);
        self::assertEqualsWithDelta(700_000, TunisianPayroll::fromGross($gross, 0, true, 1)['net'], 1);
        // Le net convenu baisse avec les journées non payées
        $slip = TunisianPayroll::fromNet(846_089, 1);
        self::assertSame([1_000_000, 38_462, 961_538], [$slip['baseGross'], $slip['unpaidDeduction'], $slip['gross']]);
        self::assertLessThan(846_089, $slip['net']);
    }

    public function testLowIncomesPayNoIncomeTax(): void
    {
        // 450 DT brut : base annuelle sous 5 000 DT, ni IRPP ni CSS
        $s = TunisianPayroll::fromGross(450_000);
        self::assertSame([0, 0], [$s['irpp'], $s['css']]);
        self::assertSame(0, TunisianPayroll::annualTax(5_000_000));
        self::assertSame(750_000 + 2_500_000 + 3_000_000, TunisianPayroll::annualTax(30_000_000));
    }

    public function testWorkingDaysSkipRestDays(): void
    {
        // 1er au 7 décembre 2026 (mardi → lundi) : sans jour de repos choisi, le dimanche ne compte pas
        self::assertSame(6, TunisianPayroll::workingDays(new \DateTimeImmutable('2026-12-01'), new \DateTimeImmutable('2026-12-07'), '2026-12'));
        // Repos le lundi et le mardi
        self::assertSame(5, TunisianPayroll::workingDays(new \DateTimeImmutable('2026-12-01'), new \DateTimeImmutable('2026-12-07'), '2026-12', [1, 2]));
        // Seuls les jours du mois comptent
        self::assertSame(2, TunisianPayroll::workingDays(new \DateTimeImmutable('2026-11-28'), new \DateTimeImmutable('2026-12-02'), '2026-12'));
    }

    public function testDetailedLinesAndReversePayroll(): void
    {
        $s = TunisianPayroll::fromGross(1_000_000);
        $lines = array_column(TunisianPayroll::lines($s), null, 'code');
        self::assertSame('9,18 %', $lines['cnss']['employeeRateLabel']);
        self::assertSame('16,57 %', $lines['cnss']['employerRateLabel']);
        self::assertSame(-91_800, $lines['cnss']['employee']);
        self::assertSame(1_000_000, $lines['cnss']['base']);
        self::assertSame($s['net'], $lines['net']['employee']);
        self::assertSame($s['employerCost'], $lines['cost']['employer']);
        self::assertSame($s['employerCost'] - $s['gross'], $lines['deductions']['employer']);

        $brackets = TunisianPayroll::brackets((int) $s['annualBase']);
        self::assertSame((int) $s['annualBase'], array_sum(array_column($brackets, 'base')));
        self::assertEqualsWithDelta($s['irpp'] * 12, array_sum(array_column($brackets, 'tax')), 12);

        $r = TunisianPayroll::reverse(846_089);
        self::assertSame(1_000_000, $r['gross']);
        self::assertSame(0, $r['rounding']);
    }

    public function testAOneOffBonusIsTaxedAtTheMarginalRateNotTwelveTimes(): void
    {
        TunisianPayroll::forMonth('2026-12');
        $slip = TunisianPayroll::fromGross(1_000_000);
        $bonus = [['code' => 'bonus', 'label' => 'Prime exceptionnelle', 'amount' => 500_000]];
        $with = TunisianPayroll::withExtras($slip, $bonus);
        // Ancienne méthode : comme si la prime revenait chaque mois (1 500 DT × 12)
        $asIfMonthly = TunisianPayroll::fromGross(1_500_000);

        self::assertSame(1_500_000, $with['gross']);
        self::assertSame($asIfMonthly['cnss'], $with['cnss']);
        self::assertLessThan($asIfMonthly['irpp'], $with['irpp']);
        self::assertGreaterThan($slip['irpp'], $with['irpp']);
        self::assertSame($with['gross'] - $with['cnss'] - $with['irpp'] - $with['css'], $with['net']);

        // L'impôt en plus est celui de l'année avec la prime, moins celui de l'année sans
        $taxable = 500_000 - ($with['cnss'] - $slip['cnss']);
        $annual = $slip['annualTaxable'] + $taxable;
        $base = max(0, $annual - (int) min(round($annual * 0.1), 2_000_000));
        self::assertSame($slip['irpp'] + TunisianPayroll::annualTax($base) - TunisianPayroll::annualTax($slip['annualBase']), $with['irpp']);

        // Le transport, lui, revient chaque mois : annualisé comme le salaire
        $transport = TunisianPayroll::withExtras($slip, [['code' => 'transport', 'label' => 'Transport', 'amount' => 500_000]]);
        self::assertSame($asIfMonthly['irpp'], $transport['irpp']);
    }
}
