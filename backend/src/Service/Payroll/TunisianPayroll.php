<?php

namespace App\Service\Payroll;

/**
 * Bulletin de paie d'un salarié en Tunisie (calcul pur, montants en millimes).
 *
 * - CNSS salarié 9,18 % du brut (régime général) ; part patronale 16,57 %.
 * - IRPP : barème annuel de la loi de finances 2025, sur le salaire imposable annualisé
 *   (brut − CNSS) × 12, moins les frais professionnels (10 %, plafonnés à 2 000 DT par an),
 *   moins les déductions pour charges de famille (chef de famille 300 DT, 100 DT par enfant, 4 enfants au plus).
 * - Contribution sociale de solidarité (CSS) : 0,5 % du revenu net imposable au-delà de 5 000 DT par an.
 * - Journées non payées (arrêt maladie, congé sans solde, absence non justifiée) : brut du mois / 26 par jour.
 *
 * Ces règles sont celles en vigueur au moment de l'écriture : le comptable reste la référence.
 */
final class TunisianPayroll
{
    public const CNSS_EMPLOYEE = 0.0918;
    public const CNSS_EMPLOYER = 0.1657;
    public const WORK_ACCIDENT = 0.005;
    public const TFP = 0.02;
    public const FOPROLOS = 0.01;
    public const WORKING_DAYS = 26;

    /** Barème annuel de l'IRPP (LF 2025) : [plafond de la tranche en DT, taux]. */
    public const BRACKETS = [[5000, 0.0], [10000, 0.15], [20000, 0.25], [30000, 0.30], [40000, 0.33], [50000, 0.36], [70000, 0.38], [\PHP_INT_MAX, 0.40]];
    public const PROFESSIONAL_RATE = 0.10;
    public const PROFESSIONAL_CAP = 2_000_000;
    public const HEAD_OF_FAMILY = 300_000;
    public const PER_CHILD = 100_000;
    public const MAX_CHILDREN = 4;
    public const CSS_RATE = 0.005;
    public const CSS_THRESHOLD = 5_000_000;

    /**
     * Bulletin à partir du brut du mois (avant retenue des journées non payées).
     *
     * @return array<string, int|float>
     */
    public static function fromGross(int $monthlyGross, int $unpaidDays = 0, bool $headOfFamily = false, int $children = 0): array
    {
        $unpaidDays = max(0, min(self::WORKING_DAYS, $unpaidDays));
        $deduction = (int) round($monthlyGross * $unpaidDays / self::WORKING_DAYS);
        $gross = $monthlyGross - $deduction;
        $cnss = (int) round($gross * self::CNSS_EMPLOYEE);
        $taxable = $gross - $cnss;

        $annual = $taxable * 12;
        $professional = (int) min(round($annual * self::PROFESSIONAL_RATE), self::PROFESSIONAL_CAP);
        $family = ($headOfFamily ? self::HEAD_OF_FAMILY : 0) + min(max(0, $children), self::MAX_CHILDREN) * self::PER_CHILD;
        $base = max(0, $annual - $professional - $family);
        $irpp = (int) round(self::annualTax($base) / 12);
        $css = (int) round(max(0, $base - self::CSS_THRESHOLD) * self::CSS_RATE / 12);
        $net = $gross - $cnss - $irpp - $css;

        $employer = [
            'cnssEmployer' => (int) round($gross * self::CNSS_EMPLOYER),
            'workAccident' => (int) round($gross * self::WORK_ACCIDENT),
            'tfp' => (int) round($gross * self::TFP),
            'foprolos' => (int) round($gross * self::FOPROLOS),
        ];

        return [
            'baseGross' => $monthlyGross,
            'unpaidDays' => $unpaidDays,
            'dayRate' => (int) round($monthlyGross / self::WORKING_DAYS),
            'unpaidDeduction' => $deduction,
            'gross' => $gross,
            'cnss' => $cnss,
            'taxable' => $taxable,
            'annualTaxable' => $annual,
            'professionalExpenses' => $professional,
            'familyDeductions' => $family,
            'annualBase' => $base,
            'irpp' => $irpp,
            'css' => $css,
            'net' => $net,
        ] + $employer + ['employerCost' => $gross + array_sum($employer)];
    }

    /**
     * Bulletin quand le salaire convenu est un net : on retrouve le brut qui donne ce net pour un mois complet,
     * puis on retire les journées non payées sur ce brut.
     *
     * @return array<string, int|float>
     */
    public static function fromNet(int $monthlyNet, int $unpaidDays = 0, bool $headOfFamily = false, int $children = 0): array
    {
        return self::fromGross(self::grossForNet($monthlyNet, $headOfFamily, $children), $unpaidDays, $headOfFamily, $children);
    }

    /** Brut (au millime) dont le net d'un mois complet est le plus proche du net voulu, sans le dépasser. */
    public static function grossForNet(int $net, bool $headOfFamily = false, int $children = 0): int
    {
        if ($net <= 0) {
            return 0;
        }
        [$low, $high] = [$net, $net * 3];
        while ($low < $high) {
            $mid = intdiv($low + $high + 1, 2);
            if (self::fromGross($mid, 0, $headOfFamily, $children)['net'] <= $net) {
                $low = $mid;
            } else {
                $high = $mid - 1;
            }
        }
        // Le net peut tomber un millime sous la cible (arrondis) : on garde le brut juste au-dessus s'il est plus proche
        $next = self::fromGross($low + 1, 0, $headOfFamily, $children)['net'];
        $current = self::fromGross($low, 0, $headOfFamily, $children)['net'];

        return abs($next - $net) < abs($current - $net) ? $low + 1 : $low;
    }

    /** IRPP annuel (millimes) sur une base annuelle (millimes). */
    public static function annualTax(int $base): int
    {
        $tax = 0.0;
        $floor = 0;
        foreach (self::BRACKETS as [$ceiling, $rate]) {
            $ceiling = \PHP_INT_MAX === $ceiling ? \PHP_INT_MAX : $ceiling * 1000;
            if ($base <= $floor) {
                break;
            }
            $tax += (min($base, $ceiling) - $floor) * $rate;
            $floor = $ceiling;
        }

        return (int) round($tax);
    }

    /**
     * Jours ouvrables d'une période comptés dans un mois : les jours de repos du salarié ne comptent pas
     * (le dimanche s'il n'en a pas).
     *
     * @param list<int> $restDays jours ISO 1 (lundi) à 7 (dimanche)
     */
    public static function workingDays(\DateTimeImmutable $from, \DateTimeImmutable $to, string $month, array $restDays = []): int
    {
        $start = new \DateTimeImmutable($month.'-01');
        $end = $start->modify('last day of this month');
        $from = max($from, $start);
        $to = min($to, $end);
        $rest = [] === $restDays ? [7] : $restDays;
        $days = 0;
        for ($d = $from; $d <= $to; $d = $d->modify('+1 day')) {
            if (!\in_array((int) $d->format('N'), $rest, true)) {
                ++$days;
            }
        }

        return $days;
    }
}
