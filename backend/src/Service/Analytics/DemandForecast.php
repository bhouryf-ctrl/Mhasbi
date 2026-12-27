<?php

namespace App\Service\Analytics;

use App\Entity\Cafe;
use App\Entity\Reservation;
use App\Entity\TeamGoal;
use App\Service\Payroll\TunisianHolidays;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Demande attendue, jour par jour : les ventes habituelles (SalesForecast), corrigées par ce que l'on sait déjà.
 *
 * - Fête ou 31 décembre : l'effet mesuré l'an dernier, le même jour, face aux semaines d'avant.
 * - Réservations : les personnes réservées en plus de l'habitude, au ticket moyen par personne.
 * - Objectif fixé par le gérant ou le propriétaire : il l'emporte sur tout.
 *
 * Une fête et ses réservations sont la même demande : on garde la plus forte, sans les additionner.
 * Moins de réservations que d'habitude ne baisse rien : elles peuvent encore arriver.
 */
final class DemandForecast
{
    /** En dessous de 10 %, l'écart de l'an dernier est du bruit */
    private const EVENT_MIN = 0.1;
    private const EVENT_RANGE = [0.3, 3.0];
    /** Une salle réservée ne fait pas plus que doubler une journée */
    private const BOOKING_MAX = 2.0;
    /** Réservations passées comptées : aussi les absents, car on compare des réservations à des réservations */
    private const BOOKED = [Reservation::PENDING, Reservation::CONFIRMED, Reservation::ARRIVED, Reservation::LEFT, Reservation::NO_SHOW];

    public function __construct(private readonly EntityManagerInterface $em, private readonly SalesForecast $sales)
    {
    }

    /**
     * expected : prévision ; target : l'objectif fixé, sinon la prévision ; factor : à appliquer aux quantités habituelles.
     *
     * @return array<string, array{usual: ?int, basis: int, guests: int, usualGuests: float, event: ?string, lastYear: ?float, needsEstimate: bool, reason: ?string, expected: ?int, goal: ?int, target: ?int, factor: float}>
     */
    public function days(Cafe $cafe, \DateTimeImmutable $from, \DateTimeImmutable $to, \DateTimeImmutable $today): array
    {
        $usual = $this->sales->revenue($cafe, $from, $to, $today);
        $comparable = [];
        foreach (array_keys($usual) as $date) {
            $comparable[$date] = SalesForecast::comparableDays(new \DateTimeImmutable($date), $today);
        }
        $booked = $this->guests($cafe, array_merge(array_keys($usual), ...array_values($comparable)));
        $spend = array_sum($booked) > 0 ? $this->spendPerGuest($cafe, $today) : null;
        $goals = [];
        foreach ($this->em->createQuery('SELECT g FROM App\Entity\TeamGoal g WHERE g.cafe = :cafe AND g.period = :day AND g.startsOn BETWEEN :from AND :to')
            ->setParameters(['cafe' => $cafe, 'day' => 'day', 'from' => $from, 'to' => $to])->getResult() as $g) {
            /** @var TeamGoal $g */
            $goals[$g->getStartsOn()->format('Y-m-d')] = $g->getRevenueTarget();
        }

        $out = [];
        foreach ($usual as $date => $u) {
            $base = $u['revenue'];
            $guests = $booked[$date] ?? 0;
            $before = array_map(static fn (string $d) => $booked[$d] ?? 0, $comparable[$date]);
            $usualGuests = [] === $before ? 0.0 : array_sum($before) / \count($before);
            [$event, $lastYear] = $this->event($cafe, new \DateTimeImmutable($date));

            $factor = 1.0;
            $reason = null;
            if (null !== $lastYear && abs($lastYear - 1) >= self::EVENT_MIN) {
                $factor = max(self::EVENT_RANGE[0], min(self::EVENT_RANGE[1], $lastYear));
                $reason = 'event';
            }
            if (null !== $spend && null !== $base && $base > 0 && $guests > $usualGuests) {
                $booking = min(self::BOOKING_MAX, 1 + ($guests - $usualGuests) * $spend / $base);
                if ($booking > $factor) {
                    $factor = $booking;
                    $reason = 'bookings';
                }
            }
            $expected = null === $base ? null : (int) round($base * $factor);
            $goal = ($goals[$date] ?? 0) > 0 ? $goals[$date] : null;
            if (null !== $goal) {
                $factor = null !== $base && $base > 0 ? $goal / $base : 1.0;
                $reason = 'goal';
            }
            $out[$date] = [
                'usual' => $base, 'basis' => $u['basis'], 'guests' => $guests, 'usualGuests' => round($usualGuests, 1),
                'event' => $event, 'lastYear' => $lastYear, 'needsEstimate' => null !== $event && null === $lastYear && null === $goal,
                'reason' => $reason, 'expected' => $expected, 'goal' => $goal, 'target' => $goal ?? $expected, 'factor' => $factor,
            ];
        }

        return $out;
    }

    /**
     * Quantités attendues par article : les quantités habituelles du jour, au même rythme que les ventes attendues.
     *
     * @return array<string, array<int, float>> date => article => quantité
     */
    public function quantities(Cafe $cafe, \DateTimeImmutable $from, \DateTimeImmutable $to, \DateTimeImmutable $today): array
    {
        $quantities = $this->sales->quantities($cafe, $from, $to, $today);
        foreach ($this->days($cafe, $from, $to, $today) as $date => $d) {
            $quantities[$date] = array_map(static fn (float|int $q) => $q * $d['factor'], $quantities[$date] ?? []);
        }

        return $quantities;
    }

    /** Ticket moyen par personne sur 8 semaines ; null si les couverts ne sont pas comptés. */
    public function spendPerGuest(Cafe $cafe, \DateTimeImmutable $today): ?int
    {
        $row = $this->em->getConnection()->fetchAssociative(
            'SELECT SUM(total_collected - partner_discount) AS revenue, SUM(covers) AS covers FROM cash_closure
              WHERE cafe_id = :cafe AND status = :v AND covers > 0 AND total_collected > 0 AND business_date >= :from AND business_date < :to',
            ['cafe' => $cafe->getId(), 'v' => \App\Enum\DocumentStatus::Validated->value, 'from' => $today->modify('-56 days')->format('Y-m-d'), 'to' => $today->format('Y-m-d')],
        );

        return false === $row || (int) $row['covers'] <= 0 ? null : intdiv((int) $row['revenue'], (int) $row['covers']);
    }

    /** @return array{0: ?string, 1: ?float} nom de la fête, et ventes de l'an dernier ce jour-là face à l'habitude (1,3 = +30 %) */
    private function event(Cafe $cafe, \DateTimeImmutable $day): array
    {
        $name = self::events((int) $day->format('Y'))[$day->format('Y-m-d')] ?? null;
        if (null === $name) {
            return [null, null];
        }
        $before = array_search($name, self::events((int) $day->format('Y') - 1), true);
        if (false === $before) {
            return [$name, null];
        }
        $last = new \DateTimeImmutable($before);
        $days = SalesForecast::comparableDays($last, $last);
        $sales = $this->sales->revenues($cafe, [$before, ...$days]);
        $usual = array_values(array_intersect_key($sales, array_flip($days)));

        return [$name, isset($sales[$before]) && \count($usual) >= 2 ? round($sales[$before] / (array_sum($usual) / \count($usual)), 3) : null];
    }

    /** @return array<string, string> date => fête ; avec le 31 décembre, qui n'est pas férié mais change les ventes */
    private static function events(int $year): array
    {
        return TunisianHolidays::forYear($year) + [$year.'-12-31' => 'Réveillon du 31 décembre'];
    }

    /**
     * @param list<string> $dates
     *
     * @return array<string, int> personnes réservées ce jour-là
     */
    private function guests(Cafe $cafe, array $dates): array
    {
        if ([] === $dates) {
            return [];
        }

        return array_map('intval', $this->em->getConnection()->fetchAllKeyValue(
            'SELECT starts_at::date, SUM(party_size) FROM reservation WHERE cafe_id = :cafe AND status IN (:booked) AND starts_at::date IN (:dates) GROUP BY 1',
            ['cafe' => $cafe->getId(), 'booked' => self::BOOKED, 'dates' => array_values(array_unique($dates))],
            ['booked' => \Doctrine\DBAL\ArrayParameterType::STRING, 'dates' => \Doctrine\DBAL\ArrayParameterType::STRING],
        ));
    }
}
