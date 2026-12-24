<?php

namespace App\Service\Analytics;

use App\Entity\Cafe;
use App\Enum\DocumentStatus;
use Doctrine\DBAL\Connection;

/**
 * Ventes prévues, jour par jour : la moyenne des mêmes jours de la semaine déjà passés.
 *
 * Un jour de Ramadan se compare à des jours de Ramadan (ceux de cette année déjà passés, sinon ceux de
 * l'an dernier), un jour normal à des jours hors Ramadan. Sert au planning, aux achats et à la trésorerie.
 */
final class SalesForecast
{
    /** Mêmes jours de la semaine pris en compte, au plus */
    public const WEEKS = 4;

    public function __construct(private readonly Connection $db)
    {
    }

    /**
     * Jours passés comparables à un jour, du plus récent au plus ancien.
     *
     * @return list<string> dates AAAA-MM-JJ, toutes avant $today
     */
    public static function comparableDays(\DateTimeImmutable $day, \DateTimeImmutable $today): array
    {
        $ramadan = TunisianCalendar::isRamadan($day);
        $limit = $today->format('Y-m-d');
        $days = [];
        // Semaine lointaine : on remonte d'abord jusqu'au dernier même jour déjà passé
        $gap = max(0, (int) $today->diff($day)->format('%r%a'));
        for ($k = 1 + intdiv($gap, 7), $last = $k + 3 * self::WEEKS; $k <= $last && \count($days) < self::WEEKS; ++$k) {
            $d = $day->modify(sprintf('-%d days', 7 * $k));
            if ($d->format('Y-m-d') < $limit && TunisianCalendar::isRamadan($d) === $ramadan) {
                $days[] = $d->format('Y-m-d');
            }
        }
        if ($ramadan && \count($days) < 2) {
            foreach (TunisianCalendar::lastRamadanSameWeekday($day, self::WEEKS - \count($days)) as $d) {
                $days[] = $d->format('Y-m-d');
            }
        }

        return $days;
    }

    /**
     * Chiffre d'affaires prévu (TTC, remises partenaires retirées) pour chaque jour.
     * null : pas assez d'historique ; 0 : jour habituellement fermé.
     *
     * @return array<string, array{revenue: ?int, basis: int}>
     */
    public function revenue(Cafe $cafe, \DateTimeImmutable $from, \DateTimeImmutable $to, \DateTimeImmutable $today): array
    {
        $comparable = self::comparableOver($from, $to, $today);
        $actual = $this->revenues($cafe, array_merge([], ...array_values($comparable)));
        // Un jour sans vente n'est « fermé » que si l'établissement vendait déjà à cette période
        $first = $this->firstSale($cafe);
        $out = [];
        foreach ($comparable as $date => $days) {
            $values = array_values(array_intersect_key($actual, array_flip($days)));
            $open = array_filter($days, static fn (string $d) => null !== $first && $d >= $first);
            $out[$date] = ['revenue' => [] !== $values ? (int) round(array_sum($values) / \count($values)) : (\count($open) >= 2 ? 0 : null), 'basis' => \count($values)];
        }

        return $out;
    }

    /**
     * Quantités prévues par article, jour par jour.
     *
     * @return array<string, array<int, float>> date => article => quantité
     */
    public function quantities(Cafe $cafe, \DateTimeImmutable $from, \DateTimeImmutable $to, \DateTimeImmutable $today): array
    {
        $comparable = self::comparableOver($from, $to, $today);
        $dates = array_values(array_unique(array_merge([], ...array_values($comparable))));
        $sold = [];
        if ([] !== $dates) {
            foreach ($this->db->fetchAllAssociative(
                'SELECT c.business_date AS date, l.article_id AS article, SUM(l.quantity) AS quantity
                   FROM sale_line l JOIN cash_closure c ON c.id = l.closure_id
                  WHERE c.cafe_id = :cafe AND c.status != :reading AND c.business_date IN (:dates)
                  GROUP BY c.business_date, l.article_id',
                ['cafe' => $cafe->getId(), 'reading' => DocumentStatus::Reading->value, 'dates' => $dates],
                ['dates' => \Doctrine\DBAL\ArrayParameterType::STRING],
            ) as $r) {
                $sold[$r['date']][(int) $r['article']] = (int) $r['quantity'];
            }
        }
        $out = [];
        foreach ($comparable as $date => $days) {
            $known = array_intersect_key($sold, array_flip($days));
            $out[$date] = [];
            foreach ($known as $articles) {
                foreach ($articles as $id => $quantity) {
                    // Ligne sans article reconnu : pas de recette, rien à acheter
                    if (0 !== $id) {
                        $out[$date][$id] = ($out[$date][$id] ?? 0) + $quantity / \count($known);
                    }
                }
            }
        }

        return $out;
    }

    /**
     * Ventes prévues heure par heure d'après l'heure des tickets (caisse et tables). Les heures d'après minuit
     * restent à la journée qui a commencé : 1 h du matin est l'heure 25.
     *
     * @return array<string, array<int, int>> date => heure => montant ; vide pour un jour sans tickets comparables
     */
    public function hourly(Cafe $cafe, \DateTimeImmutable $from, \DateTimeImmutable $to, \DateTimeImmutable $today): array
    {
        $comparable = self::comparableOver($from, $to, $today);
        $dates = array_values(array_unique(array_merge([], ...array_values($comparable))));
        if ([] === $dates) {
            return [];
        }
        $byDay = [];
        foreach ($this->db->fetchAllAssociative(
            'SELECT x.date, x.hour, SUM(x.amount) AS amount FROM (
                SELECT t.business_date AS date, (t.created_at::date - t.business_date) * 24 + EXTRACT(HOUR FROM t.created_at)::int AS hour, t.total AS amount
                  FROM register_ticket t WHERE t.cafe_id = :cafe AND t.status = \'paid\' AND t.business_date IN (:dates)
                UNION ALL
                SELECT c.business_date, (o.created_at::date - c.business_date) * 24 + EXTRACT(HOUR FROM o.created_at)::int, l.quantity * l.unit_price
                  FROM table_order o JOIN cash_closure c ON c.id = o.closure_id JOIN order_line l ON l.order_id = o.id
                 WHERE o.cafe_id = :cafe AND o.status IN (\'validated\', \'served\') AND c.business_date IN (:dates)
             ) x GROUP BY x.date, x.hour',
            ['cafe' => $cafe->getId(), 'dates' => $dates],
            ['dates' => \Doctrine\DBAL\ArrayParameterType::STRING],
        ) as $r) {
            $byDay[$r['date']][(int) $r['hour']] = (int) $r['amount'];
        }
        $out = [];
        foreach ($comparable as $date => $days) {
            $known = array_intersect_key($byDay, array_flip($days));
            $out[$date] = [];
            foreach ($known as $hours) {
                foreach ($hours as $h => $amount) {
                    $out[$date][$h] = ($out[$date][$h] ?? 0) + $amount / \count($known);
                }
            }
            $out[$date] = array_map(static fn ($v) => (int) round($v), $out[$date]);
            ksort($out[$date]);
        }

        return $out;
    }

    /**
     * Chiffre d'affaires réel des jours donnés ; un jour sans vente n'a pas d'entrée.
     *
     * @param list<string> $dates
     *
     * @return array<string, int>
     */
    public function revenues(Cafe $cafe, array $dates): array
    {
        if ([] === $dates) {
            return [];
        }
        $rows = $this->db->fetchAllKeyValue(
            'SELECT business_date, SUM(COALESCE(total_collected, 0) - partner_discount)
               FROM cash_closure
              WHERE cafe_id = :cafe AND status != :reading AND business_date IN (:dates)
              GROUP BY business_date HAVING SUM(COALESCE(total_collected, 0)) > 0',
            ['cafe' => $cafe->getId(), 'reading' => DocumentStatus::Reading->value, 'dates' => array_values(array_unique($dates))],
            ['dates' => \Doctrine\DBAL\ArrayParameterType::STRING],
        );

        return array_map('intval', $rows);
    }

    private function firstSale(Cafe $cafe): ?string
    {
        $first = $this->db->fetchOne('SELECT MIN(business_date) FROM cash_closure WHERE cafe_id = :cafe AND total_collected > 0', ['cafe' => $cafe->getId()]);

        return \is_string($first) ? $first : null;
    }

    /** @return array<string, list<string>> */
    private static function comparableOver(\DateTimeImmutable $from, \DateTimeImmutable $to, \DateTimeImmutable $today): array
    {
        $out = [];
        for ($d = $from; $d <= $to; $d = $d->modify('+1 day')) {
            $out[$d->format('Y-m-d')] = self::comparableDays($d, $today);
        }

        return $out;
    }
}
