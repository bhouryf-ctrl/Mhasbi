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
        $out = ['leave' => 0, 'unpaid' => 0, 'sick' => 0, 'absences' => 0, 'absenceDates' => [], 'requests' => []];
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
        $out['absenceDates'] = array_keys($absent);
        $out['absences'] = \count($absent);

        return $out;
    }

    /**
     * Congé annuel de l'année de $date : acquis (1 jour par mois travaillé jusqu'au mois de $date), pris, demandé, reste.
     *
     * @return array{year: int, acquired: int, taken: int, pending: int, remaining: int}
     */
    public function leaveBalance(Employee $employee, \DateTimeImmutable $date): array
    {
        $year = (int) $date->format('Y');
        $first = new \DateTimeImmutable($year.'-01-01');
        $hired = $employee->getHiredOn();
        $from = null !== $hired && $hired > $first ? $hired : $first;
        $months = $from > $date ? 0 : ((int) $date->format('n')) - ((int) $from->format('n')) + 1;
        $acquired = min(self::LEAVE_PER_YEAR, max(0, $months) * self::LEAVE_PER_MONTH);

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

        return ['year' => $year, 'acquired' => $acquired, 'taken' => $taken, 'pending' => $pending, 'remaining' => $acquired - $taken];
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
