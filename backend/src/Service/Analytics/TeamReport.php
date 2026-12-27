<?php

namespace App\Service\Analytics;

use App\Entity\Cafe;
use App\Entity\Shift;
use App\Service\Accounting\AccountingReport;
use App\Service\Accounting\Period;
use App\Service\Hr\TeamCost;
use Doctrine\ORM\EntityManagerInterface;

/**
 * « Équipe et prévision » dans les Analyses : ce que coûtent les produits et l'équipe pour 100 DT vendus, ce que
 * rapporte une heure travaillée, et les ventes attendues jour par jour.
 */
final class TeamReport
{
    public const WEEKS = 8;
    private const AHEAD = 14;
    /** Repère courant de la restauration : produits et équipe sous 65 % des ventes hors taxe */
    public const PRIME_LIMIT = 65.0;

    public function __construct(
        private readonly EntityManagerInterface $em,
        private readonly SalesForecast $forecast,
        private readonly DemandForecast $demand,
        private readonly TeamCost $team,
        private readonly AccountingReport $accounting,
    ) {
    }

    /** @return array<string, mixed> */
    public function build(Cafe $cafe, \DateTimeImmutable $today, bool $seesPay): array
    {
        $today = $today->setTime(0, 0);
        $first = $today->modify('monday this week')->modify(sprintf('-%d weeks', self::WEEKS));
        $last = $today->modify('monday this week')->modify('-1 day');
        $dates = self::dates($first, $last);
        $sales = $this->forecast->revenues($cafe, $dates);
        /** @var list<Shift> $shifts */
        $shifts = $this->em->createQuery('SELECT s, e FROM App\Entity\Shift s JOIN s.employee e WHERE s.cafe = :cafe AND s.date BETWEEN :from AND :to')
            ->setParameters(['cafe' => $cafe, 'from' => $first, 'to' => $last])->getResult();
        [$minutes, $cost, $missing] = $this->team->byDay($cafe, $dates, $shifts, $seesPay);

        $weeks = [];
        foreach (array_chunk($dates, 7) as $week) {
            $pick = static fn (array $by): int => (int) array_sum(array_intersect_key($by, array_flip($week)));
            $statement = $this->accounting->incomeStatement($cafe, Period::between(new \DateTimeImmutable($week[0]), new \DateTimeImmutable($week[6])));
            $net = (int) $statement['revenueExclTax'];
            $goods = (int) $statement['costOfGoodsSold']['total'];
            $percent = static fn (int $v): ?float => $net > 0 && $v > 0 ? round($v / $net * 100, 1) : null;
            $material = $percent($goods);
            $staff = $seesPay ? $percent($pick($cost)) : null;
            $weeks[] = [
                'weekStart' => $week[0],
                'sales' => $pick($sales),
                'minutes' => $pick($minutes),
                'materialPercent' => $material,
                'staffPercent' => $staff,
                // Un des deux manque : le total serait trompeur
                'primePercent' => null === $material || null === $staff ? null : round($material + $staff, 1),
                'salesPerHour' => self::perHour($week, $sales, $minutes),
            ];
        }

        $weekdays = [];
        for ($n = 1; $n <= 7; ++$n) {
            $same = array_values(array_filter($dates, static fn (string $d) => (int) (new \DateTimeImmutable($d))->format('N') === $n));
            $weekdays[] = ['weekday' => $n, 'salesPerHour' => self::perHour($same, $sales, $minutes)];
        }

        $ahead = [];
        foreach ($this->demand->days($cafe, $today, $today->modify(sprintf('+%d days', self::AHEAD - 1)), $today) as $date => $f) {
            $ahead[] = ['date' => $date, 'revenue' => $f['expected'], 'basis' => $f['basis']];
        }

        return [
            'seesPay' => $seesPay,
            'primeLimit' => self::PRIME_LIMIT,
            'weeks' => $weeks,
            'weekdays' => $weekdays,
            'forecast' => $ahead,
            'accuracy' => $this->accuracy($cafe, $today),
            'missingSalaries' => array_values($missing),
        ];
    }

    /** Ventes par heure travaillée, sur les seuls jours qui ont à la fois des ventes et un planning. */
    private static function perHour(array $dates, array $sales, array $minutes): ?int
    {
        $s = $m = 0;
        foreach ($dates as $d) {
            if (($minutes[$d] ?? 0) > 0 && ($sales[$d] ?? 0) > 0) {
                $s += $sales[$d];
                $m += $minutes[$d];
            }
        }

        return $m > 0 ? (int) round($s * 60 / $m) : null;
    }

    /**
     * Prévision des 14 derniers jours, refaite comme si chaque jour était à venir, comparée aux ventes réelles.
     *
     * @return array{days: list<array{date: string, expected: int, actual: int}>, errorPercent: ?float}
     */
    public function accuracy(Cafe $cafe, \DateTimeImmutable $today): array
    {
        $dates = self::dates($today->modify(sprintf('-%d days', self::AHEAD)), $today->modify('-1 day'));
        $actual = $this->forecast->revenues($cafe, $dates);
        $days = [];
        foreach ($dates as $d) {
            $day = new \DateTimeImmutable($d);
            $expected = $this->forecast->revenue($cafe, $day, $day, $day)[$d]['revenue'];
            if (null !== $expected && isset($actual[$d])) {
                $days[] = ['date' => $d, 'expected' => $expected, 'actual' => $actual[$d]];
            }
        }
        $sold = array_sum(array_column($days, 'actual'));
        $error = array_sum(array_map(static fn ($d) => abs($d['expected'] - $d['actual']), $days));

        return ['days' => $days, 'errorPercent' => \count($days) >= 5 && $sold > 0 ? round($error / $sold * 100, 1) : null];
    }

    /** @return list<string> */
    private static function dates(\DateTimeImmutable $from, \DateTimeImmutable $to): array
    {
        $out = [];
        for ($d = $from; $d <= $to; $d = $d->modify('+1 day')) {
            $out[] = $d->format('Y-m-d');
        }

        return $out;
    }
}
