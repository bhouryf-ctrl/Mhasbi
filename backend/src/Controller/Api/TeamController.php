<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\Employee;
use App\Entity\Shift;
use App\Service\Payroll\TunisianHolidays;
use App\Enum\Feature;
use App\Exception\BusinessRuleException;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\Routing\Attribute\Route;

/**
 * Équipe et planning : employés, créneaux de travail, semaine type à recopier.
 */
#[Route('/api')]
final class TeamController extends ApiController
{
    #[Route('/employees', methods: ['GET'])]
    public function employees(): JsonResponse
    {
        $employees = $this->em->getRepository(Employee::class)->findBy(['cafe' => $this->cafe()], ['active' => 'DESC', 'name' => 'ASC']);

        return $this->json(array_map($this->employee(...), $employees));
    }

    /** { name, role?, phone?, weeklyHours? } */
    #[Route('/employees', methods: ['POST'])]
    public function createEmployee(Request $request): JsonResponse
    {
        $employee = new Employee($this->cafe(), '');
        $this->fillEmployee($employee, Payload::fromRequest($request));
        $this->em->persist($employee);
        $this->em->flush();

        return $this->json($this->employee($employee), 201);
    }

    /** Mise à jour ; active = false retire l'employé de l'équipe sans effacer ses anciens plannings. */
    #[Route('/employees/{id}', methods: ['PUT'], requirements: ['id' => '\d+'])]
    public function updateEmployee(int $id, Request $request): JsonResponse
    {
        $employee = $this->own(Employee::class, $id);
        $this->fillEmployee($employee, Payload::fromRequest($request));
        $this->em->flush();

        return $this->json($this->employee($employee));
    }

    /**
     * Planning d'une semaine (du lundi au dimanche) contenant la date « week ».
     */
    #[Route('/planning', methods: ['GET'])]
    public function week(Request $request): JsonResponse
    {
        $monday = self::monday(Payload::fromArray($request->query->all())->date('week') ?? new \DateTimeImmutable('today'));
        $shifts = $this->shifts($monday);

        $minutes = [];
        foreach ($shifts as $shift) {
            $id = $shift->getEmployee()->getId();
            $minutes[$id] = ($minutes[$id] ?? 0) + $shift->durationMinutes();
        }
        $team = [];
        $warnings = [];
        foreach ($this->em->getRepository(Employee::class)->findBy(['cafe' => $this->cafe()], ['name' => 'ASC']) as $employee) {
            $planned = $minutes[$employee->getId()] ?? 0;
            if (!$employee->isActive() && 0 === $planned) {
                continue;
            }
            $team[] = $this->employee($employee) + ['plannedMinutes' => $planned];
            $contract = $employee->getWeeklyHours();
            if (null !== $contract && $planned > $contract * 60) {
                $warnings[] = sprintf('%s : %s prévues pour %d h au contrat.', $employee->getName(), self::hours($planned), $contract);
            } elseif (null === $contract && $planned > 48 * 60) {
                $warnings[] = sprintf('%s : %s prévues, plus que les 48 h par semaine du régime général.', $employee->getName(), self::hours($planned));
            }
        }
        $holidays = TunisianHolidays::between($monday, $monday->modify('+6 days'));

        return $this->json([
            'weekStart' => $monday->format('Y-m-d'),
            'weekEnd' => $monday->modify('+6 days')->format('Y-m-d'),
            'employees' => $team,
            'shifts' => array_map(self::shift(...), $shifts),
            'totalMinutes' => array_sum($minutes),
            'warnings' => $warnings,
            'holidays' => array_map(static fn (string $d, string $n) => ['date' => $d, 'name' => $n], array_keys($holidays), $holidays),
        ]);
    }

    /**
     * Coût de l'équipe de la semaine comparé aux ventes prévues. Le coût (donc les salaires) reste au propriétaire ;
     * les ventes suivent le réglage « L'argent du mois » ; les heures à revoir sont montrées à tout gérant.
     */
    #[Route('/planning/cost', methods: ['GET'])]
    public function cost(Request $request, \App\Service\Hr\TeamCost $cost): JsonResponse
    {
        $monday = self::monday(Payload::fromArray($request->query->all())->date('week') ?? new \DateTimeImmutable('today'));
        $user = $this->getUser();

        return $this->json($cost->week($this->cafe(), $monday, $this->shifts($monday), $this->seesPay(), $user instanceof \App\Entity\User && $this->cafe()->showsMoneyTo($user)));
    }

    /**
     * Planning de la personne connectée (compte lié à une personne de l'équipe), semaine par semaine.
     * Ouvert aux employés : ils ne voient que leurs propres services.
     */
    #[Route('/my-planning', methods: ['GET'])]
    public function mine(Request $request): JsonResponse
    {
        $monday = self::monday(Payload::fromArray($request->query->all())->date('week') ?? new \DateTimeImmutable('today'));
        $user = $this->getUser();
        $employee = $user instanceof \App\Entity\User ? $user->getEmployee() : null;
        $shifts = null === $employee ? [] : array_values(array_filter($this->shifts($monday), static fn (Shift $s) => $s->getEmployee() === $employee));

        return $this->json([
            'weekStart' => $monday->format('Y-m-d'),
            'weekEnd' => $monday->modify('+6 days')->format('Y-m-d'),
            'linked' => null !== $employee,
            'employee' => $employee?->getName(),
            'shifts' => array_map(self::shift(...), $shifts),
            'totalMinutes' => array_sum(array_map(static fn (Shift $s) => $s->durationMinutes(), $shifts)),
            // Pointage : « Je commence » ou « Je termine » sur le service du moment
            'clock' => null === $employee ? null : $this->myClock($employee),
            // Comment le pointage est contrôlé : l'appli demande le code ou la position
            'clockCheck' => $this->cafe()->getClockCheck(),
        ]);
    }

    /** { employeeId, date, start: "08:00", end: "15:00", note? } */
    #[Route('/shifts', methods: ['POST'])]
    public function createShift(Request $request): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $employee = $this->own(Employee::class, $in->int('employeeId'));
        try {
            $shift = new Shift($employee, self::requiredDate($in), $in->time('start'), $in->time('end'), $in->string('note', null, 120) ?: null);
            $shift->setPost($in->string('post', null, 40));
        } catch (\InvalidArgumentException $e) {
            throw new BusinessRuleException([$e->getMessage()]);
        }
        $this->checkOverlap($shift);
        $this->checkWeeklyRest($shift);
        $this->em->persist($shift);
        $this->em->flush();

        return $this->json(self::shift($shift), 201);
    }

    #[Route('/shifts/{id}', methods: ['PUT'], requirements: ['id' => '\d+'])]
    public function updateShift(int $id, Request $request): JsonResponse
    {
        $shift = $this->own(Shift::class, $id);
        $in = Payload::fromRequest($request);
        try {
            $shift->update(
                $in->has('employeeId') ? $this->own(Employee::class, $in->int('employeeId')) : $shift->getEmployee(),
                self::requiredDate($in),
                $in->time('start'),
                $in->time('end'),
                $in->string('note', null, 120) ?: null,
            );
            if ($in->has('post')) {
                $shift->setPost($in->string('post', null, 40));
            }
        } catch (\InvalidArgumentException $e) {
            throw new BusinessRuleException([$e->getMessage()]);
        }
        $this->checkOverlap($shift);
        $this->checkWeeklyRest($shift);
        $this->em->flush();

        return $this->json(self::shift($shift));
    }

    /**
     * Feuille de présence : { status: present | late | absent | null, note? }.
     * Pointer un service à venir n'a pas de sens : seulement aujourd'hui et avant.
     */
    #[Route('/shifts/{id}/attendance', methods: ['PUT'], requirements: ['id' => '\d+'])]
    public function attendance(int $id, Request $request): JsonResponse
    {
        $shift = $this->own(Shift::class, $id);
        if ($shift->getDate() > new \DateTimeImmutable('today')) {
            throw new BusinessRuleException(['La présence se relève le jour même ou après.']);
        }
        $in = Payload::fromRequest($request);
        try {
            $shift->setAttendance($in->string('status', null, 10) ?: null, $in->string('note', null, 120) ?: null);
        } catch (\InvalidArgumentException $e) {
            throw new BusinessRuleException([$e->getMessage()]);
        }
        $this->em->flush();

        return $this->json(self::shift($shift));
    }

    #[Route('/shifts/{id}', methods: ['DELETE'], requirements: ['id' => '\d+'])]
    public function deleteShift(int $id): JsonResponse
    {
        $this->em->remove($this->own(Shift::class, $id));
        $this->em->flush();

        return $this->json(null, 204);
    }

    /**
     * Recopie le planning d'une semaine sur une autre : { from, to, replace? }.
     * Sans replace, refuse si la semaine cible contient déjà des créneaux.
     */
    #[Route('/planning/copy', methods: ['POST'])]
    public function copy(Request $request): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $from = self::monday($in->date('from') ?? throw new BusinessRuleException(['Semaine à recopier obligatoire.']));
        $to = self::monday($in->date('to') ?? throw new BusinessRuleException(['Semaine de destination obligatoire.']));
        if ($from == $to) {
            throw new BusinessRuleException(['Choisissez une autre semaine.']);
        }
        $existing = $this->shifts($to);
        if ([] !== $existing && !$in->bool('replace', false)) {
            throw new BusinessRuleException(['Cette semaine a déjà un planning. Confirmez pour le remplacer.']);
        }
        foreach ($existing as $shift) {
            $this->em->remove($shift);
        }
        $days = (int) $from->diff($to)->format('%r%a');
        $copied = 0;
        foreach ($this->shifts($from) as $shift) {
            if (!$shift->getEmployee()->isActive()) {
                continue;
            }
            $this->em->persist($copy = new Shift($shift->getEmployee(), $shift->getDate()->modify(sprintf('%+d days', $days)), $shift->getStartMinute(), $shift->getEndMinute(), $shift->getNote()));
            $copy->setPost($shift->getPost());
            ++$copied;
        }
        $this->em->flush();

        return $this->json(['copied' => $copied]);
    }

    // ---

    private function fillEmployee(Employee $employee, Payload $in): void
    {
        $hours = $in->positiveInt('weeklyHours');
        if (null !== $hours && ($hours < 1 || $hours > 84)) {
            throw new BusinessRuleException(['Heures par semaine : entre 1 et 84.']);
        }
        $employee->update(
            $in->requiredString('name', 80),
            $in->string('role', null, 60) ?: null,
            $in->string('phone', null, 30) ?: null,
            $hours,
            $in->bool('active', true),
        );
        if ($in->has('posts')) {
            $employee->setPosts($in->strings('posts'));
        }
        // Paie fermée : le salaire n'est ni montré ni modifiable, on garde celui enregistré
        $salary = $this->seesPay() ? $in->positiveInt('monthlySalary') : $employee->getMonthlySalary();
        $employee->setContract($salary ?: null, $in->date('hiredOn'));
        if ($this->seesPay() && $in->has('payFrequency')) {
            $employee->setPayFrequency((string) $in->string('payFrequency'));
        }
        // Payé à la journée (dailyRate en millimes) : le salaire mensuel de référence devient ce montant × 26
        if ($this->seesPay() && $in->has('dailyRate')) {
            $rate = $in->positiveInt('dailyRate');
            if (null !== $rate && $rate > 1_000_000) {
                throw new BusinessRuleException(['Salaire à la journée : 1 000 DT au plus.']);
            }
            $employee->setDailyRate($rate ?: null);
        }
        if ($this->seesPay() && ($in->has('salaryBasis') || $in->has('headOfFamily') || $in->has('cnssNumber'))) {
            $employee->setPayslipDetails((string) $in->string('salaryBasis', $employee->getSalaryBasis()), (bool) $in->bool('headOfFamily', $employee->isHeadOfFamily()),
                $in->has('cnssNumber') ? $in->string('cnssNumber', null, 20) : $employee->getCnssNumber());
        }
        if ($in->has('children') || $in->has('livesFar') || $in->has('preferredShift') || $in->has('restDays')) {
            $children = $in->positiveInt('children', $employee->getChildren());
            if ($children < 0 || $children > 20) {
                throw new BusinessRuleException(['Nombre d\'enfants : entre 0 et 20.']);
            }
            $employee->setSituation($children, $in->bool('livesFar', $employee->livesFar()), (string) $in->string('preferredShift', $employee->getPreferredShift()),
                $in->has('restDays') ? $in->ints('restDays') : $employee->getRestDays());
        }
    }

    /** Repos hebdomadaire obligatoire : au moins un jour sans service par semaine (lundi à dimanche). */
    private function checkWeeklyRest(Shift $shift): void
    {
        $monday = self::monday($shift->getDate());
        $days = [$shift->getDate()->format('Y-m-d') => true];
        foreach ($this->shifts($monday) as $other) {
            if ($other !== $shift && $other->getEmployee() === $shift->getEmployee()) {
                $days[$other->getDate()->format('Y-m-d')] = true;
            }
        }
        if (\count($days) >= 7) {
            throw new BusinessRuleException([sprintf('%s travaillerait les 7 jours de la semaine : un jour de repos par semaine est obligatoire (24 heures de suite).', $shift->getEmployee()->getName())]);
        }
    }

    /** Un employé ne peut pas avoir deux services qui se chevauchent. */
    private function checkOverlap(Shift $shift): void
    {
        [$start, $end] = $shift->span();
        $around = $this->em->createQueryBuilder()
            ->select('s')->from(Shift::class, 's')
            ->where('s.employee = :e AND s.date BETWEEN :a AND :b')
            ->setParameter('e', $shift->getEmployee())
            ->setParameter('a', $shift->getDate()->modify('-1 day'))
            ->setParameter('b', $shift->getDate()->modify('+1 day'))
            ->getQuery()->getResult();
        foreach ($around as $other) {
            if ($other === $shift) {
                continue;
            }
            [$s, $e] = $other->span();
            if ($start < $e && $s < $end) {
                throw new BusinessRuleException([sprintf('%s travaille déjà de %s à %s ce jour-là.', $shift->getEmployee()->getName(), self::clock($other->getStartMinute()), self::clock($other->getEndMinute()))]);
            }
        }
    }

    /** @return list<Shift> */
    private function shifts(\DateTimeImmutable $monday): array
    {
        return $this->em->createQueryBuilder()
            ->select('s', 'e')->from(Shift::class, 's')->join('s.employee', 'e')
            ->where('s.cafe = :c AND s.date BETWEEN :a AND :b')
            ->setParameter('c', $this->cafe())
            ->setParameter('a', $monday)
            ->setParameter('b', $monday->modify('+6 days'))
            ->orderBy('s.date')->addOrderBy('s.startMinute')->addOrderBy('e.name')
            ->getQuery()->getResult();
    }

    private static function requiredDate(Payload $in): \DateTimeImmutable
    {
        return $in->date('date') ?? throw new BusinessRuleException(['Date du service obligatoire.']);
    }

    private static function monday(\DateTimeImmutable $date): \DateTimeImmutable
    {
        return $date->modify('-'.((int) $date->format('N') - 1).' days');
    }

    private static function clock(int $minute): string
    {
        return sprintf('%02d:%02d', intdiv($minute, 60), $minute % 60);
    }

    private static function hours(int $minutes): string
    {
        return 0 === $minutes % 60 ? sprintf('%d h', intdiv($minutes, 60)) : sprintf('%d h %02d', intdiv($minutes, 60), $minutes % 60);
    }

    /** Salaires : paie ouverte, et réservés au propriétaire (le gérant ne les voit ni ne les modifie). */
    private function seesPay(): bool
    {
        return $this->cafe()->hasFeature(Feature::Payroll) && $this->isGranted('ROLE_OWNER');
    }

    /** Le salaire n'est montré qu'avec la paie ouverte, au propriétaire. */
    private function employee(Employee $e): array
    {
        $payroll = $this->seesPay();

        return ['id' => $e->getId(), 'name' => $e->getName(), 'role' => $e->getRole(), 'phone' => $e->getPhone(), 'weeklyHours' => $e->getWeeklyHours(), 'active' => $e->isActive(),
            'monthlySalary' => $payroll ? $e->getMonthlySalary() : null, 'hiredOn' => $e->getHiredOn()?->format('Y-m-d'),
            'children' => $e->getChildren(), 'livesFar' => $e->livesFar(), 'preferredShift' => $e->getPreferredShift(), 'restDays' => $e->getRestDays(), 'posts' => $e->getPosts()]
            + ($payroll ? ['dailyRate' => $e->getDailyRate(), 'payFrequency' => $e->getPayFrequency(), 'salaryBasis' => $e->getSalaryBasis(), 'headOfFamily' => $e->isHeadOfFamily(), 'cnssNumber' => $e->getCnssNumber()] : []);
    }

    /** Pointage possible maintenant pour la personne : { action: in | out, … } ou null */
    private function myClock(Employee $employee): ?array
    {
        $now = \App\Service\Reservations\Reservations::now();
        $shifts = $this->em->createQuery('SELECT s FROM App\Entity\Shift s WHERE s.employee = :e AND s.date >= :from AND s.date <= :to ORDER BY s.date ASC, s.startMinute ASC')
            ->setParameters(['e' => $employee, 'from' => $now->setTime(0, 0)->modify('-1 day'), 'to' => $now->setTime(0, 0)])->getResult();
        $next = AttendanceController::nextClock($shifts, $now);

        return null === $next ? null : ['action' => $next['action']] + AttendanceController::view($next['shift']);
    }

    private static function shift(Shift $s): array
    {
        return [
            'id' => $s->getId(),
            'employeeId' => $s->getEmployee()->getId(),
            'employee' => $s->getEmployee()->getName(),
            'date' => $s->getDate()->format('Y-m-d'),
            'start' => self::clock($s->getStartMinute()),
            'end' => self::clock($s->getEndMinute()),
            'overnight' => $s->getEndMinute() <= $s->getStartMinute(),
            'minutes' => $s->durationMinutes(),
            'note' => $s->getNote(),
            'post' => $s->getPost(),
            'attendance' => $s->getAttendance(),
            'attendanceNote' => $s->getAttendanceNote(),
            'clockIn' => null === $s->getClockIn() ? null : Shift::hhmm($s->getClockIn()),
            'clockOut' => null === $s->getClockOut() ? null : Shift::hhmm($s->getClockOut()),
            'clockInProof' => $s->getClockInProof(),
            'clockOutProof' => $s->getClockOutProof(),
            'lateMinutes' => $s->lateMinutes(),
        ];
    }
}
