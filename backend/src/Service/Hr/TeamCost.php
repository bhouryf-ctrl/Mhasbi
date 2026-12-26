<?php

namespace App\Service\Hr;

use App\Entity\Cafe;
use App\Entity\Employee;
use App\Entity\Shift;
use App\Service\Accounting\AccountingReport;
use App\Service\Accounting\Period;
use App\Service\Analytics\SalesForecast;
use App\Service\Payroll\TunisianPayroll;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Coût de l'équipe d'une semaine de planning, comparé aux ventes (réelles pour les jours passés, prévues pour
 * les autres), et heures où l'équipe est trop juste ou trop nombreuse.
 */
final class TeamCost
{
    /** Au-delà de cette part des ventes hors taxe, le planning est signalé (repère courant : 25 à 35 %) */
    public const HIGH_PERCENT = 35.0;
    /** Ventes par personne : trop juste au-dessus de 1,6 fois la moyenne de la semaine, trop nombreux sous 0,4 fois */
    private const BUSY = 1.6;
    private const QUIET = 0.4;

    public function __construct(
        private readonly EntityManagerInterface $em,
        private readonly SalesForecast $forecast,
        private readonly AccountingReport $accounting,
    ) {
    }

    /**
     * Coût d'une heure de travail pour l'employeur : salaire brut, cotisations patronales, transport et prime de
     * présence, ramenés aux heures du contrat (48 h par défaut). null : salaire pas encore saisi.
     */
    public static function hourlyCost(Employee $e, ?float $workAccidentRate = null): ?int
    {
        $salary = $e->isPaidByDay() ? (int) $e->getDailyRate() * TunisianPayroll::WORKING_DAYS : (int) $e->getMonthlySalary();
        if ($salary <= 0) {
            return null;
        }
        $regime = match ($e->getContractType()) {
            'sivp' => TunisianPayroll::REGIME_SIVP,
            'karama' => TunisianPayroll::REGIME_KARAMA,
            default => TunisianPayroll::REGIME_GENERAL,
        };
        TunisianPayroll::forMonth(null, $e->getCafe()->getPayrollRates());
        $slip = 'gross' === $e->getSalaryBasis()
            ? TunisianPayroll::fromGross($salary, 0, $e->isHeadOfFamily(), $e->getChildren(), $workAccidentRate, 0, $regime)
            : TunisianPayroll::fromNet($salary, 0, $e->isHeadOfFamily(), $e->getChildren(), $workAccidentRate, 0, $regime);
        $month = (int) $slip['employerCost'] + $e->getTransportAllowance() + $e->getAttendanceBonus();

        return (int) round($month / (min(48, $e->getWeeklyHours() ?: 48) * 52 / 12));
    }

    /**
     * @param list<Shift> $shifts services de la semaine
     *
     * @return array<string, mixed>
     */
    public function week(Cafe $cafe, \DateTimeImmutable $monday, array $shifts, bool $seesPay, bool $seesMoney): array
    {
        $sunday = $monday->modify('+6 days');
        $today = $cafe->businessDay();
        $dates = array_map(static fn (int $i) => $monday->modify("+$i days")->format('Y-m-d'), range(0, 6));
        $forecast = $this->forecast->revenue($cafe, $monday, $sunday, $today);
        $actual = $this->forecast->revenues($cafe, array_values(array_filter($dates, static fn (string $d) => $d < $today->format('Y-m-d'))));

        // Ventes hors taxe et coût des produits : d'après les 28 derniers jours
        [$exclTax, $material] = $seesPay ? $this->ratios($cafe, $today) : [1.0, null];

        [$minutes, $cost, $missing] = $this->byDay($cafe, $dates, $shifts, $seesPay);

        $days = [];
        foreach ($dates as $d) {
            // Jour passé : ce qui a été vendu ; sinon la prévision
            $past = $d < $today->format('Y-m-d');
            $sales = $past ? ($actual[$d] ?? 0) : $forecast[$d]['revenue'];
            $days[] = ['date' => $d, 'minutes' => $minutes[$d], 'actual' => $past, 'sales' => $sales, 'basis' => $forecast[$d]['basis'], 'cost' => $cost[$d]];
        }
        $known = array_filter($days, static fn (array $d) => null !== $d['sales']);
        $sales = array_sum(array_column($known, 'sales'));
        $knownCost = array_sum(array_column($known, 'cost'));
        $knownMinutes = array_sum(array_column($known, 'minutes'));
        $percent = static fn (int $c, ?int $s) => null === $s || $s <= 0 ? null : round($c / ($s * $exclTax) * 100, 1);
        $weekPercent = $seesPay && $knownCost > 0 ? $percent($knownCost, $sales) : null;

        return [
            'weekStart' => $monday->format('Y-m-d'),
            'seesPay' => $seesPay,
            'seesMoney' => $seesMoney,
            'highPercent' => self::HIGH_PERCENT,
            'days' => array_map(static fn (array $d) => [
                'date' => $d['date'], 'minutes' => $d['minutes'], 'actual' => $d['actual'], 'basis' => $d['basis'],
                'sales' => $seesMoney ? $d['sales'] : null,
                'cost' => $seesPay ? $d['cost'] : null,
                'percent' => $seesPay && $d['cost'] > 0 ? $percent($d['cost'], $d['sales']) : null,
                'salesPerHour' => $seesMoney && $d['minutes'] > 0 && null !== $d['sales'] ? (int) round($d['sales'] * 60 / $d['minutes']) : null,
            ], $days),
            'totals' => [
                'minutes' => array_sum($minutes),
                'sales' => $seesMoney && [] !== $known ? $sales : null,
                'cost' => $seesPay ? array_sum($cost) : null,
                'percent' => $weekPercent,
                'salesPerHour' => $seesMoney && $knownMinutes > 0 && $sales > 0 ? (int) round($sales * 60 / $knownMinutes) : null,
                'materialPercent' => $material,
                'primeCostPercent' => null === $weekPercent || null === $material ? null : round($weekPercent + $material, 1),
            ],
            'missingSalaries' => array_values($missing),
            'slots' => $this->slots($cafe, $monday, $today, $shifts),
        ];
    }

    /**
     * Minutes de travail et coût de l'équipe par jour, et salariés dont le salaire manque.
     *
     * @param list<string> $dates
     * @param list<Shift>  $shifts
     *
     * @return array{0: array<string, int>, 1: array<string, int>, 2: array<int, string>}
     */
    public function byDay(Cafe $cafe, array $dates, array $shifts, bool $seesPay): array
    {
        $minutes = $cost = array_fill_keys($dates, 0);
        $missing = $hourly = [];
        foreach ($shifts as $s) {
            // Absent : pas là, et pas payé pour ce service
            if ('absent' === $s->getAttendance()) {
                continue;
            }
            $date = $s->getDate()->format('Y-m-d');
            $minutes[$date] += $s->durationMinutes();
            if ($seesPay) {
                $e = $s->getEmployee();
                $rate = $hourly[$e->getId()] ??= self::hourlyCost($e, $cafe->getWorkAccidentRate()) ?? -1;
                if ($rate < 0) {
                    $missing[$e->getId()] = $e->getName();
                } else {
                    $cost[$date] += (int) round($rate * $s->durationMinutes() / 60);
                }
            }
        }

        return [$minutes, $cost, $missing];
    }

    /** @return array{0: float, 1: ?float} part hors taxe des ventes, coût des produits en % des ventes hors taxe */
    private function ratios(Cafe $cafe, \DateTimeImmutable $today): array
    {
        $from = $today->modify('-28 days');
        $to = $today->modify('-1 day');
        $dates = [];
        for ($d = $from; $d <= $to; $d = $d->modify('+1 day')) {
            $dates[] = $d->format('Y-m-d');
        }
        $revenue = array_sum($this->forecast->revenues($cafe, $dates));
        $statement = $this->accounting->incomeStatement($cafe, Period::between($from, $to));
        $net = (int) $statement['revenueExclTax'];
        if ($revenue <= 0 || $net <= 0) {
            return [1.0, null];
        }
        $cost = (int) $statement['costOfGoodsSold']['total'];

        return [min(1.0, $net / $revenue), $cost > 0 ? round($cost / $net * 100, 1) : null];
    }

    /**
     * Heures à revoir, à partir d'aujourd'hui : ventes prévues par personne présente, comparées à la moyenne de
     * la semaine. Les heures qui se suivent sont réunies.
     *
     * @param list<Shift> $shifts
     *
     * @return list<array{date: string, from: string, to: string, staff: float, kind: string}>
     */
    private function slots(Cafe $cafe, \DateTimeImmutable $monday, \DateTimeImmutable $today, array $shifts): array
    {
        if ([] === $shifts) {
            return [];
        }
        $hourly = $this->forecast->hourly($cafe, $monday, $monday->modify('+6 days'), $today);
        $staff = [];
        foreach ($shifts as $s) {
            if ('absent' === $s->getAttendance()) {
                continue;
            }
            $start = $s->getStartMinute();
            $end = $start + $s->durationMinutes();
            for ($h = intdiv($start, 60); $h * 60 < $end; ++$h) {
                $staff[$s->getDate()->format('Y-m-d')][$h] = ($staff[$s->getDate()->format('Y-m-d')][$h] ?? 0) + (min($end, ($h + 1) * 60) - max($start, $h * 60)) / 60;
            }
        }
        $sales = $people = 0;
        foreach ($staff as $date => $hours) {
            // Un jour sans tickets comparables ne dit rien sur le rythme
            if ([] !== ($hourly[$date] ?? [])) {
                $sales += array_sum($hourly[$date]);
                $people += array_sum($hours);
            }
        }
        if ($sales <= 0 || $people <= 0) {
            return [];
        }
        $average = $sales / $people;
        $found = [];
        foreach ($staff as $date => $hours) {
            if ($date < $today->format('Y-m-d') || [] === ($hourly[$date] ?? [])) {
                continue;
            }
            $current = null;
            for ($h = 0; $h <= 32; ++$h) {
                $n = $hours[$h] ?? 0;
                $amount = $hourly[$date][$h] ?? 0;
                $kind = match (true) {
                    $amount > self::BUSY * $average * max($n, 0.5) => 'under',
                    $n >= 2 && $amount < self::QUIET * $average * $n => 'over',
                    default => null,
                };
                if (null !== $current && $current['kind'] === $kind) {
                    ++$current['hours'];
                    $current['staff'] += $n;
                    $current['weight'] += abs($amount - $average * $n);
                    continue;
                }
                if (null !== $current) {
                    $found[] = $current;
                }
                $current = null === $kind ? null : ['date' => $date, 'start' => $h, 'hours' => 1, 'staff' => $n, 'kind' => $kind, 'weight' => abs($amount - $average * $n)];
            }
        }
        // Les plus gros écarts d'abord retenus, puis remis dans l'ordre de la semaine
        usort($found, static fn ($a, $b) => $b['weight'] <=> $a['weight']);
        $found = \array_slice($found, 0, 6);
        usort($found, static fn ($a, $b) => [$a['date'], $a['start']] <=> [$b['date'], $b['start']]);

        return array_map(static fn (array $s) => [
            'date' => $s['date'],
            'from' => sprintf('%02d:00', $s['start'] % 24),
            'to' => sprintf('%02d:00', ($s['start'] + $s['hours']) % 24),
            'staff' => round($s['staff'] / $s['hours'], 1),
            'kind' => $s['kind'],
        ], $found);
    }
}
