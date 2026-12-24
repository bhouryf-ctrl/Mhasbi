<?php

namespace App\Service\Analytics;

use App\Entity\Cafe;
use App\Service\Payroll\TunisianHolidays;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Calendrier tunisien du commerce : Ramadan, Aïd, jours fériés et vacances scolaires,
 * avec l'effet sur les ventes (ventes moyennes par jour pendant la période, comparées aux 4 semaines
 * d'avant), et la même période l'an dernier.
 *
 * Les dates du Ramadan et des fêtes religieuses sont prévues (elles peuvent bouger d'un jour) ;
 * celles des vacances scolaires sont approchées : à corriger si besoin.
 */
final class TunisianCalendar
{
    /** Ramadan : premier et dernier jour prévus */
    public const RAMADAN = [
        2024 => ['2024-03-11', '2024-04-09'],
        2025 => ['2025-03-01', '2025-03-29'],
        2026 => ['2026-02-18', '2026-03-19'],
        2027 => ['2027-02-08', '2027-03-09'],
        2028 => ['2028-01-28', '2028-02-25'],
    ];

    /** Vacances scolaires (dates approchées, à vérifier chaque année) : mois-jour de début et de fin */
    private const SCHOOL = [
        ['Vacances d\'hiver', '12-21', '01-04'],
        ['Vacances de printemps', '03-15', '03-29'],
        ['Vacances d\'été', '07-01', '09-14'],
    ];

    /** Le jour tombe-t-il pendant le Ramadan (dates prévues) ? */
    public static function isRamadan(\DateTimeImmutable $day): bool
    {
        $d = $day->format('Y-m-d');
        $r = self::RAMADAN[(int) $day->format('Y')] ?? null;

        return null !== $r && $d >= $r[0] && $d <= $r[1];
    }

    /**
     * Jours du Ramadan de l'an dernier tombant le même jour de la semaine (pour comparer un jour de Ramadan
     * quand le Ramadan de cette année vient de commencer).
     *
     * @return list<\DateTimeImmutable>
     */
    public static function lastRamadanSameWeekday(\DateTimeImmutable $day, int $max = 4): array
    {
        $r = self::RAMADAN[(int) $day->format('Y') - 1] ?? null;
        if (null === $r) {
            return [];
        }
        $days = [];
        for ($d = new \DateTimeImmutable($r[0]); $d->format('Y-m-d') <= $r[1] && \count($days) < $max; $d = $d->modify('+1 day')) {
            if ($d->format('N') === $day->format('N')) {
                $days[] = $d;
            }
        }

        return $days;
    }

    public function __construct(private readonly EntityManagerInterface $em)
    {
    }

    /** @return list<array{key: string, name: string, from: string, to: string, approximate: bool}> */
    public static function events(int $year): array
    {
        $events = [];
        if (isset(self::RAMADAN[$year])) {
            $events[] = ['key' => 'ramadan', 'name' => 'Ramadan', 'from' => self::RAMADAN[$year][0], 'to' => self::RAMADAN[$year][1], 'approximate' => true];
        }
        foreach (TunisianHolidays::forYear($year) as $date => $name) {
            $key = str_contains($name, 'Aïd el-Fitr') ? 'fitr' : (str_contains($name, 'Aïd el-Idha') ? 'idha' : 'holiday-'.substr($date, 5));
            // Les deux jours d'Aïd forment un seul événement
            $last = array_key_last($events);
            if (null !== $last && $events[$last]['key'] === $key) {
                $events[$last]['to'] = $date;
                continue;
            }
            $events[] = ['key' => $key, 'name' => preg_replace('/ \(2e jour\)$/', '', $name) ?? $name, 'from' => $date, 'to' => $date, 'approximate' => !isset(TunisianHolidays::FIXED[substr($date, 5)])];
        }
        foreach (self::SCHOOL as $i => [$name, $from, $to]) {
            $start = $year.'-'.$from;
            $end = ($to < $from ? $year + 1 : $year).'-'.$to;
            $events[] = ['key' => 'school-'.$i, 'name' => $name, 'from' => $start, 'to' => $end, 'approximate' => true];
        }
        usort($events, static fn ($a, $b) => $a['from'] <=> $b['from']);

        return $events;
    }

    /**
     * Événements des 12 derniers mois et des 90 prochains jours : effet sur les ventes et comparaison avec l'an dernier.
     */
    public function analyze(Cafe $cafe, \DateTimeImmutable $today): array
    {
        $year = (int) $today->format('Y');
        $daily = $this->dailySales($cafe, $today->modify('-2 years -60 days'), $today);
        $past = [];
        $upcoming = [];
        $current = [];
        foreach ([$year - 1, $year, $year + 1] as $y) {
            foreach (self::events($y) as $e) {
                $from = new \DateTimeImmutable($e['from']);
                $to = new \DateTimeImmutable($e['to']);
                $previous = $this->lastYear($e, $y);
                $lastYear = null === $previous ? null : $this->effect($daily, new \DateTimeImmutable($previous['from']), new \DateTimeImmutable($previous['to']), self::baseline($previous, $y - 1));
                if ($to < $today && $from >= $today->modify('-365 days')) {
                    $past[] = $e + ['effect' => $this->effect($daily, $from, $to, self::baseline($e, $y)), 'lastYear' => $lastYear];
                } elseif ($from <= $today && $to >= $today) {
                    // En ce moment (Ramadan commencé, vacances) : l'effet des jours déjà finis, et l'an dernier
                    $yesterday = $today->modify('-1 day');
                    $current[] = $e + [
                        'day' => (int) $from->diff($today)->format('%a') + 1, 'daysLeft' => (int) $today->diff($to)->format('%a'),
                        'effect' => $yesterday >= $from ? $this->effect($daily, $from, $yesterday, self::baseline($e, $y)) : null,
                        'lastYear' => $lastYear, 'advice' => self::advice($e, $lastYear),
                    ];
                } elseif ($from >= $today && $from <= $today->modify('+90 days')) {
                    $upcoming[] = $e + ['inDays' => (int) $today->diff($from)->format('%a'), 'lastYear' => $lastYear, 'advice' => self::advice($e, $lastYear)];
                }
            }
        }

        return [
            'today' => $today->format('Y-m-d'),
            'current' => $current,
            'upcoming' => $upcoming,
            'past' => array_reverse($past),
            'notice' => 'Dates du Ramadan et des fêtes religieuses prévues (elles peuvent bouger d\'un jour) ; vacances scolaires approchées. Effet = ventes moyennes par jour pendant la période, comparées aux 4 semaines d\'avant.',
        ];
    }

    /** Début de la période de comparaison : l'Aïd el-Fitr se compare aux 4 semaines avant le Ramadan, pas au Ramadan lui-même */
    private static function baseline(array $event, int $year): ?\DateTimeImmutable
    {
        return 'fitr' === $event['key'] && isset(self::RAMADAN[$year]) ? new \DateTimeImmutable(self::RAMADAN[$year][0]) : null;
    }

    /** La même fête l'année d'avant (le Ramadan et l'Aïd changent de date chaque année). */
    private function lastYear(array $event, int $year): ?array
    {
        foreach (self::events($year - 1) as $e) {
            if ($e['key'] === $event['key']) {
                return $e;
            }
        }

        return null;
    }

    /**
     * @param array<string, int> $daily jour => ventes
     *
     * @return array{perDay: ?int, before: ?int, change: ?float, days: int}|null
     */
    private function effect(array $daily, \DateTimeImmutable $from, \DateTimeImmutable $to, ?\DateTimeImmutable $baseFrom = null): ?array
    {
        $during = self::average($daily, $from, $to);
        if (null === $during['average']) {
            return null;
        }
        $baseFrom ??= $from;
        $before = self::average($daily, $baseFrom->modify('-28 days'), $baseFrom->modify('-1 day'));
        $change = null !== $before['average'] && $before['average'] > 0 ? round(($during['average'] - $before['average']) / $before['average'] * 100, 1) : null;

        return ['perDay' => $during['average'], 'before' => $before['average'], 'change' => $change, 'days' => $during['days']];
    }

    /** @return array{average: ?int, days: int} moyenne des jours où l'on a vendu */
    private static function average(array $daily, \DateTimeImmutable $from, \DateTimeImmutable $to): array
    {
        $sum = 0;
        $days = 0;
        for ($d = $from; $d <= $to; $d = $d->modify('+1 day')) {
            if (isset($daily[$d->format('Y-m-d')])) {
                $sum += $daily[$d->format('Y-m-d')];
                ++$days;
            }
        }

        return ['average' => $days > 0 ? intdiv($sum, $days) : null, 'days' => $days];
    }

    private static function advice(array $event, ?array $lastYear): ?string
    {
        if (null === $lastYear || null === $lastYear['change']) {
            return null;
        }
        $pct = str_replace('.', ',', (string) abs($lastYear['change']));
        if ($lastYear['change'] <= -10) {
            return sprintf('L\'an dernier, vos ventes par jour ont baissé de %s %% : prévoyez moins de stock et adaptez les horaires et l\'équipe.', $pct);
        }
        if ($lastYear['change'] >= 10) {
            return sprintf('L\'an dernier, vos ventes par jour ont monté de %s %% : prévoyez plus de stock et de monde.', $pct);
        }

        return 'L\'an dernier, cette période a peu changé vos ventes.';
    }

    /** @return array<string, int> jour => ventes encaissées (clôtures validées) */
    private function dailySales(Cafe $cafe, \DateTimeImmutable $from, \DateTimeImmutable $to): array
    {
        $rows = $this->em->getConnection()->fetchAllKeyValue(
            // Ventes encaissées, remises partenaires retirées
            'SELECT business_date, SUM(total_collected - partner_discount) FROM cash_closure WHERE cafe_id = :cafe AND status = :v AND business_date BETWEEN :from AND :to GROUP BY business_date',
            ['cafe' => $cafe->getId(), 'v' => \App\Enum\DocumentStatus::Validated->value, 'from' => $from->format('Y-m-d'), 'to' => $to->format('Y-m-d')],
        );

        return array_map('intval', $rows);
    }
}
