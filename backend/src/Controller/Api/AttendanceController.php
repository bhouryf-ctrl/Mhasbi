<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\Employee;
use App\Entity\Shift;
use App\Entity\User;
use App\Exception\BusinessRuleException;
use App\Service\Reservations\Reservations;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\Routing\Attribute\Route;

/**
 * Pointage : l'employé touche « Je commence » puis « Je termine » sur son téléphone.
 * Le retard est noté d'office ; le gérant voit les retards, départs avant l'heure et heures en plus.
 */
#[Route('/api')]
final class AttendanceController extends ApiController
{
    /** On peut pointer son arrivée jusqu'à 2 h avant le début du service */
    private const EARLY_WINDOW = 120;
    /** … et son départ jusqu'à 6 h après la fin prévue */
    private const LATE_WINDOW = 360;

    /** Ce que l'employé peut pointer maintenant : { action: in | out | null, shift } */
    public static function nextClock(array $shifts, \DateTimeImmutable $now): ?array
    {
        foreach ($shifts as $s) {
            $minute = self::minuteOf($s, $now);
            if (null !== $s->getClockIn() && null === $s->getClockOut() && $minute <= $s->plannedEnd() + self::LATE_WINDOW) {
                return ['action' => 'out', 'shift' => $s];
            }
        }
        foreach ($shifts as $s) {
            $minute = self::minuteOf($s, $now);
            if (null === $s->getClockIn() && $minute >= $s->getStartMinute() - self::EARLY_WINDOW && $minute <= $s->plannedEnd()) {
                return ['action' => 'in', 'shift' => $s];
            }
        }

        return null;
    }

    /** { action: in | out } : pointer maintenant (heure du serveur, à Tunis) */
    #[Route('/my-planning/clock', methods: ['POST'])]
    public function clock(Request $request): JsonResponse
    {
        $user = $this->getUser();
        $employee = $user instanceof User ? $user->getEmployee() : null;
        if (null === $employee) {
            throw new BusinessRuleException(['Votre compte n\'est pas lié à une fiche de l\'équipe : demandez au gérant.']);
        }
        $action = Payload::fromRequest($request)->string('action', '');
        $now = Reservations::now();
        $next = self::nextClock($this->around($employee, $now), $now);
        if (null === $next || $next['action'] !== $action) {
            throw new BusinessRuleException(['in' === $action
                ? 'Aucun service à commencer maintenant au planning (on peut pointer jusqu\'à 2 h avant le début). Demandez au gérant.'
                : 'Aucun service en cours à terminer.']);
        }
        $shift = $next['shift'];
        $minute = self::minuteOf($shift, $now);
        if ('in' === $action) {
            $shift->clockIn($minute);
        } else {
            $shift->clockOut($minute);
        }
        $this->em->flush();

        return $this->json(self::view($shift) + ['message' => 'in' === $action
            ? ($shift->lateMinutes() > Shift::LATE_TOLERANCE ? sprintf('Arrivée notée à %s : %d min de retard.', Shift::hhmm($minute), $shift->lateMinutes()) : sprintf('Arrivée notée à %s. Bon service !', Shift::hhmm($minute)))
            : sprintf('Départ noté à %s. Merci et bonne fin de journée !', Shift::hhmm($minute))]);
    }

    /** Correction par le gérant (oubli de pointage) : { in: "HH:MM" | null, out: "HH:MM" | null } */
    #[Route('/shifts/{id}/clock', methods: ['PUT'], requirements: ['id' => '\d+'])]
    public function correct(int $id, Request $request): JsonResponse
    {
        $shift = $this->own(Shift::class, $id);
        if ($shift->getDate() > new \DateTimeImmutable('today')) {
            throw new BusinessRuleException(['Le pointage se corrige le jour même ou après.']);
        }
        $in = Payload::fromRequest($request);
        $clockIn = null !== $in->string('in') && '' !== $in->string('in') ? $in->time('in') : null;
        $clockOut = null !== $in->string('out') && '' !== $in->string('out') ? $in->time('out') : null;
        // Après minuit : le départ est le lendemain
        if (null !== $clockOut && $clockOut < ($clockIn ?? $shift->getStartMinute())) {
            $clockOut += 1440;
        }
        if (null === $clockIn && null !== $clockOut) {
            throw new BusinessRuleException(['Indiquez d\'abord l\'heure d\'arrivée.']);
        }
        try {
            $shift->correctClock($clockIn, $clockOut);
        } catch (\InvalidArgumentException $e) {
            throw new BusinessRuleException([$e->getMessage()]);
        }
        $this->em->flush();

        return $this->json(self::view($shift));
    }

    /**
     * Retards et heures en plus : ?from=AAAA-MM-JJ&to=AAAA-MM-JJ (par défaut la semaine en cours).
     * Pour chaque personne : services, pointés, retards, départs avant l'heure, heures en plus, oublis.
     */
    #[Route('/attendance', methods: ['GET'])]
    public function report(Request $request): JsonResponse
    {
        $q = Payload::fromArray($request->query->all());
        $today = Reservations::now()->setTime(0, 0);
        $from = $q->date('from') ?? $today->modify('monday this week');
        $to = $q->date('to') ?? $from->modify('+6 days');
        if ($to < $from || $from->diff($to)->days > 62) {
            throw new BusinessRuleException(['Choisissez une période de 2 mois au plus.']);
        }
        $shifts = $this->em->createQuery('SELECT s FROM App\Entity\Shift s WHERE s.cafe = :cafe AND s.date >= :from AND s.date <= :to ORDER BY s.date ASC, s.startMinute ASC')
            ->setParameters(['cafe' => $this->cafe(), 'from' => $from, 'to' => min($to, $today)])->getResult();
        $people = [];
        $incidents = [];
        foreach ($shifts as $s) {
            /** @var Shift $s */
            $e = $s->getEmployee();
            $p = &$people[$e->getId()];
            $p ??= ['employeeId' => $e->getId(), 'name' => $e->getName(), 'shifts' => 0, 'clocked' => 0, 'absences' => 0, 'lates' => 0, 'lateMinutes' => 0,
                'earlyMinutes' => 0, 'extraMinutes' => 0, 'plannedMinutes' => 0, 'workedMinutes' => 0, 'missingOut' => 0, 'notClocked' => 0];
            ++$p['shifts'];
            $p['plannedMinutes'] += $s->durationMinutes();
            $date = $s->getDate()->format('Y-m-d');
            if ('absent' === $s->getAttendance()) {
                ++$p['absences'];
                $incidents[] = ['date' => $date, 'shiftId' => $s->getId(), 'employeeId' => $e->getId(), 'name' => $e->getName(), 'kind' => 'absent', 'minutes' => 0, 'text' => 'Absent'];
                unset($p);
                continue;
            }
            if (null === $s->getClockIn()) {
                // Service passé sans pointage (sauf si le gérant a déjà coché la présence à la main)
                if (null === $s->getAttendance() && ($date < $today->format('Y-m-d') || self::minuteOf($s, Reservations::now()) > $s->plannedEnd())) {
                    ++$p['notClocked'];
                    $incidents[] = ['date' => $date, 'shiftId' => $s->getId(), 'employeeId' => $e->getId(), 'name' => $e->getName(), 'kind' => 'not-clocked', 'minutes' => 0,
                        'text' => sprintf('Pas de pointage (service %s–%s)', Shift::hhmm($s->getStartMinute()), Shift::hhmm($s->plannedEnd()))];
                }
                unset($p);
                continue;
            }
            ++$p['clocked'];
            if (($late = $s->lateMinutes()) > Shift::LATE_TOLERANCE) {
                ++$p['lates'];
                $p['lateMinutes'] += $late;
                $incidents[] = ['date' => $date, 'shiftId' => $s->getId(), 'employeeId' => $e->getId(), 'name' => $e->getName(), 'kind' => 'late', 'minutes' => $late,
                    'text' => sprintf('Retard de %d min (arrivé à %s au lieu de %s)', $late, Shift::hhmm($s->getClockIn()), Shift::hhmm($s->getStartMinute()))];
            }
            if (null === $s->getClockOut()) {
                if (self::minuteOf($s, Reservations::now()) > $s->plannedEnd() + self::LATE_WINDOW) {
                    ++$p['missingOut'];
                    $incidents[] = ['date' => $date, 'shiftId' => $s->getId(), 'employeeId' => $e->getId(), 'name' => $e->getName(), 'kind' => 'missing-out', 'minutes' => 0, 'text' => 'Départ non pointé'];
                }
                unset($p);
                continue;
            }
            $p['workedMinutes'] += $s->workedMinutes();
            if (($early = $s->earlyMinutes()) > Shift::LATE_TOLERANCE) {
                $p['earlyMinutes'] += $early;
                $incidents[] = ['date' => $date, 'shiftId' => $s->getId(), 'employeeId' => $e->getId(), 'name' => $e->getName(), 'kind' => 'early', 'minutes' => $early,
                    'text' => sprintf('Parti %d min avant l\'heure (à %s au lieu de %s)', $early, Shift::hhmm($s->getClockOut()), Shift::hhmm($s->plannedEnd()))];
            }
            if (($extra = $s->extraMinutes()) > Shift::LATE_TOLERANCE) {
                $p['extraMinutes'] += $extra;
                $incidents[] = ['date' => $date, 'shiftId' => $s->getId(), 'employeeId' => $e->getId(), 'name' => $e->getName(), 'kind' => 'extra', 'minutes' => $extra,
                    'text' => sprintf('%d min en plus (parti à %s au lieu de %s)', $extra, Shift::hhmm($s->getClockOut()), Shift::hhmm($s->plannedEnd()))];
            }
            unset($p);
        }
        $people = array_values($people);
        usort($people, static fn ($a, $b) => [$b['lates'] + $b['notClocked'] + $b['missingOut'], $a['name']] <=> [$a['lates'] + $a['notClocked'] + $a['missingOut'], $b['name']]);

        return $this->json([
            'from' => $from->format('Y-m-d'),
            'to' => $to->format('Y-m-d'),
            'tolerance' => Shift::LATE_TOLERANCE,
            'people' => $people,
            'incidents' => array_reverse($incidents),
            'totals' => [
                'lates' => array_sum(array_column($people, 'lates')),
                'lateMinutes' => array_sum(array_column($people, 'lateMinutes')),
                'extraMinutes' => array_sum(array_column($people, 'extraMinutes')),
                'notClocked' => array_sum(array_column($people, 'notClocked')) + array_sum(array_column($people, 'missingOut')),
            ],
            'canPay' => $this->isGranted('ROLE_OWNER'),
        ]);
    }

    /** Pointage d'un service, pour l'écran de l'employé et du gérant */
    public static function view(Shift $s): array
    {
        return [
            'shiftId' => $s->getId(),
            'date' => $s->getDate()->format('Y-m-d'),
            'start' => Shift::hhmm($s->getStartMinute()),
            'end' => Shift::hhmm($s->plannedEnd()),
            'clockIn' => null === $s->getClockIn() ? null : Shift::hhmm($s->getClockIn()),
            'clockOut' => null === $s->getClockOut() ? null : Shift::hhmm($s->getClockOut()),
            'lateMinutes' => $s->lateMinutes(),
            'earlyMinutes' => $s->earlyMinutes(),
            'extraMinutes' => $s->extraMinutes(),
            'attendance' => $s->getAttendance(),
        ];
    }

    /** Services d'hier (nuit) et d'aujourd'hui de l'employé */
    private function around(Employee $employee, \DateTimeImmutable $now): array
    {
        $today = $now->setTime(0, 0);

        return $this->em->createQuery('SELECT s FROM App\Entity\Shift s WHERE s.employee = :e AND s.date >= :from AND s.date <= :to ORDER BY s.date ASC, s.startMinute ASC')
            ->setParameters(['e' => $employee, 'from' => $today->modify('-1 day'), 'to' => $today])->getResult();
    }

    /** Minute actuelle comptée depuis minuit du jour du service (le lendemain : + 1440) */
    private static function minuteOf(Shift $s, \DateTimeImmutable $now): int
    {
        $day = new \DateTimeImmutable($s->getDate()->format('Y-m-d'));

        return intdiv($now->getTimestamp() - $day->getTimestamp(), 60);
    }
}
