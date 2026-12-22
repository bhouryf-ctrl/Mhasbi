<?php

namespace App\Service\Payroll;

use App\Entity\Employee;
use App\Entity\Shift;
use App\Entity\StaffRequest;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Journées d'un salarié tirées des demandes acceptées et de la feuille de présence :
 * congés payés, congés sans solde, arrêts maladie, absences non justifiées.
 *
 * Congé annuel (Code du travail, art. 113) : un jour ouvrable par mois de travail, 12 jours par an au plus.
 */
final class StaffDays
{
    public const LEAVE_PER_MONTH = 1;
    public const LEAVE_PER_YEAR = 12;
    public const MAX_LEAVE_PER_YEAR = 18;

    public function __construct(private readonly EntityManagerInterface $em)
    {
    }

    /** Jours ouvrables couverts par une demande (jours de repos exclus). */
    public function requestDays(StaffRequest $r): int
    {
        if (!$r->hasDays()) {
            return 0;
        }
        $total = 0;
        for ($m = $r->getStartDate()->modify('first day of this month'); $m <= $r->getEndDate(); $m = $m->modify('+1 month')) {
            $total += TunisianPayroll::workingDays($r->getStartDate(), $r->getEndDate(), $m->format('Y-m'), $r->getEmployee()?->getRestDays() ?? []);
        }

        return $total;
    }

    /**
     * Le mois d'un salarié : jours par type de demande acceptée, absences non justifiées du planning.
     *
     * @return array{leave: int, unpaid: int, sick: int, absences: int, absenceDates: list<string>, requests: list<StaffRequest>}
     */
    public function month(Employee $employee, string $month): array
    {
        $start = new \DateTimeImmutable($month.'-01');
        $end = $start->modify('last day of this month');
        $out = ['leave' => 0, 'unpaid' => 0, 'sick' => 0, 'absences' => 0, 'worked' => 0, 'workedToDate' => 0, 'absenceDates' => [], 'requests' => []];
        $covered = [];
        foreach ($this->approved($employee, $start, $end) as $r) {
            $out[$r->getKind()] += TunisianPayroll::workingDays($r->getStartDate(), $r->getEndDate(), $month, $employee->getRestDays());
            $out['requests'][] = $r;
            for ($d = max($r->getStartDate(), $start); $d <= min($r->getEndDate(), $end); $d = $d->modify('+1 day')) {
                $covered[$d->format('Y-m-d')] = true;
            }
        }

        // Absences notées au planning un jour qui n'est couvert par aucune demande acceptée
        $shifts = $this->em->createQueryBuilder()->select('s')->from(Shift::class, 's')
            ->where('s.employee = :e AND s.date >= :a AND s.date <= :b')
            ->setParameter('e', $employee)->setParameter('a', $start)->setParameter('b', $end)
            ->getQuery()->getResult();
        $absent = [];
        foreach ($shifts as $shift) {
            $day = $shift->getDate()->format('Y-m-d');
            if ('absent' === $shift->getAttendance() && !isset($covered[$day])) {
                $absent[$day] = true;
            }
        }
        ksort($absent);
        // Jours travaillés : un service au planning non noté absent (payé à la journée)
        $worked = [];
        $today = (new \DateTimeImmutable('today'))->format('Y-m-d');
        foreach ($shifts as $shift) {
            if ('absent' !== $shift->getAttendance()) {
                $worked[$shift->getDate()->format('Y-m-d')] = true;
            }
        }
        $out['worked'] = \count($worked);
        // … dont ceux déjà passés (le planning à venir n'est pas encore gagné)
        $out['workedToDate'] = \count(array_filter(array_keys($worked), static fn (string $d) => $d <= $today));
        $out['absenceDates'] = array_keys($absent);
        $out['absences'] = \count($absent);

        return $out;
    }

    /**
     * Congé annuel de l'année de $date (Code du travail, art. 113 ; à vérifier avec votre convention collective) :
     * - acquis : un jour à la fin de chaque mois travaillé (le mois en cours compte une fois fini ;
     *   le mois d'embauche compte si l'embauche a lieu au plus tard le 15), 12 jours par an au plus ;
     * - ancienneté : un jour de plus par tranche de 5 ans de service, 18 jours par an au plus en tout ;
     * - report : le solde non pris de l'année passée s'ajoute (une année au plus) ;
     * - pris (demandes acceptées), demandé (en attente), reste.
     *
     * @return array{year: int, acquired: int, months: int, seniority: int, carried: int, taken: int, pending: int, remaining: int}
     */
    public function leaveBalance(Employee $employee, \DateTimeImmutable $date, bool $withCarry = true): array
    {
        $year = (int) $date->format('Y');
        $first = new \DateTimeImmutable($year.'-01-01');
        $hired = $employee->getHiredOn();
        $from = null !== $hired && $hired > $first ? $hired : $first;
        $lastMonth = (int) $date->format('n') - ($date->format('Y-m-d') === $date->modify('last day of this month')->format('Y-m-d') ? 0 : 1);
        $firstMonth = (int) $from->format('n') + (null !== $hired && $hired > $first && (int) $hired->format('j') > 15 ? 1 : 0);
        $months = $from > $date ? 0 : max(0, $lastMonth - $firstMonth + 1);
        $base = min(self::LEAVE_PER_YEAR, $months * self::LEAVE_PER_MONTH);
        $years = null === $hired || $hired > $date ? 0 : $hired->diff($date)->y;
        $seniority = $months > 0 ? min(self::MAX_LEAVE_PER_YEAR - self::LEAVE_PER_YEAR, intdiv($years, 5)) : 0;
        // Report : seulement si les congés de l'année passée ont été suivis dans Mhasbi (café inscrit avant cette année-là)
        $tracked = $employee->getCafe()->getCreatedAt() < new \DateTimeImmutable(($year - 1).'-01-01');
        $carried = $withCarry && $tracked && null !== $hired && $hired < $first
            ? max(0, $this->leaveBalance($employee, new \DateTimeImmutable(($year - 1).'-12-31'), false)['remaining']) : 0;

        [$taken, $pending] = [0, 0];
        $requests = $this->em->createQueryBuilder()->select('r')->from(StaffRequest::class, 'r')
            ->where('r.employee = :e AND r.kind = :k AND r.status IN (:s) AND r.startDate <= :b AND r.endDate >= :a')
            ->setParameter('e', $employee)->setParameter('k', StaffRequest::LEAVE)->setParameter('s', [StaffRequest::APPROVED, StaffRequest::PENDING])
            ->setParameter('a', $first)->setParameter('b', new \DateTimeImmutable($year.'-12-31'))
            ->getQuery()->getResult();
        foreach ($requests as $r) {
            $days = 0;
            for ($m = 1; $m <= 12; ++$m) {
                $days += TunisianPayroll::workingDays($r->getStartDate(), $r->getEndDate(), sprintf('%d-%02d', $year, $m), $employee->getRestDays());
            }
            StaffRequest::APPROVED === $r->getStatus() ? $taken += $days : $pending += $days;
        }
        $acquired = $base + $seniority;

        return ['year' => $year, 'acquired' => $acquired, 'months' => $months, 'seniority' => $seniority, 'carried' => $carried,
            'taken' => $taken, 'pending' => $pending, 'remaining' => $acquired + $carried - $taken];
    }

    /**
     * Solde insuffisant ? Jours de congé qui manquent pour accepter cette demande (0 si le solde suffit),
     * en comptant le congé qui sera encore acquis d'ici la fin de l'année.
     */
    public function leaveShortfall(StaffRequest $r): int
    {
        if (StaffRequest::LEAVE !== $r->getKind() || null === $r->getEmployee() || null === $r->getStartDate()) {
            return 0;
        }
        $balance = $this->leaveBalance($r->getEmployee(), $r->getStartDate()->modify('last day of this month'));
        $days = $this->requestDays($r);
        // Les autres demandes en attente comptent aussi
        $others = $balance['pending'] - (StaffRequest::PENDING === $r->getStatus() ? $days : 0);
        $taken = $balance['taken'] - (StaffRequest::APPROVED === $r->getStatus() ? $days : 0);

        return max(0, $days + $others + $taken - $balance['acquired'] - $balance['carried']);
    }

    /** @return list<StaffRequest> demandes acceptées (hors documents) qui touchent la période */
    private function approved(Employee $employee, \DateTimeImmutable $start, \DateTimeImmutable $end): array
    {
        return $this->em->createQueryBuilder()->select('r')->from(StaffRequest::class, 'r')
            ->where('r.employee = :e AND r.status = :s AND r.kind != :d AND r.startDate <= :b AND r.endDate >= :a')
            ->setParameter('e', $employee)->setParameter('s', StaffRequest::APPROVED)->setParameter('d', StaffRequest::DOCUMENT)
            ->setParameter('a', $start)->setParameter('b', $end)
            ->orderBy('r.startDate', 'ASC')
            ->getQuery()->getResult();
    }
}
