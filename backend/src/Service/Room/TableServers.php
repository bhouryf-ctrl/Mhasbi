<?php

namespace App\Service\Room;

use App\Entity\Cafe;
use App\Entity\DiningTable;
use App\Entity\Employee;
use App\Entity\PlanningRules;
use App\Entity\Shift;
use App\Entity\StaffRequest;
use App\Entity\TableServer;
use App\Exception\BusinessRuleException;
use Doctrine\ORM\EntityManagerInterface;
use Symfony\Contracts\Service\ResetInterface;

/**
 * Qui s'occupe de quelle table, service par service, d'après le planning du jour.
 *
 * - Une personne du matin ne peut pas avoir une table le soir, et inversement ; ni une personne en congé ou notée absente.
 * - Personne en salle au planning ce jour-là : toute l'équipe est possible, le gérant n'est jamais bloqué.
 * - Un remplaçant (planning rempli, mais pas à son nom) garde ses tables pour la journée seulement.
 * - Le serveur du service d'avant garde ses tables tant que son horaire n'est pas fini, si le service suivant n'a personne.
 *
 * Après minuit, le service du soir continue (journée de vente, voir Cafe::businessDay).
 *
 * @phpstan-type Day array{date: \DateTimeImmutable, windows: array<string, array{int, int}>, shifts: array<int, list<Shift>>, leave: array<int, true>, planned: bool}
 */
final class TableServers implements ResetInterface
{
    /** Travaille à ce service / équipe sans planning / pas au planning ce jour / travaille à un autre service / congé ou absence */
    public const PLANNED = 'planned';
    public const OPEN = 'open';
    public const FREE = 'free';
    public const BUSY = 'busy';
    public const AWAY = 'away';

    /** Temps passé dans un service pour en faire partie : 3 h, ou la moitié de son propre horaire */
    private const SHARED_MINUTES = 180;

    /** @var array<string, Day> */
    private array $days = [];
    /** @var array<int, array<int, array<string, TableServer>>> café => table => service */
    private array $rows = [];

    public function __construct(private readonly EntityManagerInterface $em)
    {
    }

    public function reset(): void
    {
        $this->days = $this->rows = [];
    }

    /** Serveur de la table à cet instant : c'est à lui que la vente est comptée. */
    public function at(DiningTable $table, ?\DateTimeImmutable $at = null): ?Employee
    {
        [$day, $minute] = $this->moment($table->getCafe(), $at);

        return $this->serverFor($table, $day, self::serviceAt($day['windows'], $minute), $minute);
    }

    /** @return list<Employee> serveurs de la table au long de la journée en cours */
    public function ofDay(DiningTable $table, ?\DateTimeImmutable $at = null): array
    {
        [$day] = $this->moment($table->getCafe(), $at);
        $out = [];
        foreach (array_keys($day['windows']) as $service) {
            if (null !== $e = $this->serverFor($table, $day, $service)) {
                $out[$e->getId()] = $e;
            }
        }

        return array_values($out);
    }

    /**
     * Services de la journée, avec l'équipe et l'état de chacun (les serveurs d'abord), et les tables déjà données.
     * usual : table sans serveur à ce service parce que la personne qui l'a d'habitude ne travaille pas.
     *
     * @param list<DiningTable> $tables
     *
     * @return list<array{key: string, start: string, end: string, current: bool, planned: bool, people: list<array<string, mixed>>, assigned: object, usual: object}>
     */
    public function services(Cafe $cafe, array $tables, ?\DateTimeImmutable $at = null): array
    {
        [$day, $minute] = $this->moment($cafe, $at);
        $team = $this->team($cafe);
        $current = self::serviceAt($day['windows'], $minute);
        $out = [];
        foreach ($day['windows'] as $service => [$start, $end]) {
            $assigned = $usual = [];
            foreach ($tables as $table) {
                if (null !== $e = $this->serverFor($table, $day, $service)) {
                    $assigned[$table->getId()] = $e->getId();
                    continue;
                }
                $rows = $this->rowsOf($table);
                $row = $rows[$service] ?? $rows[TableServer::ALL_DAY] ?? null;
                if (null !== $row?->getEmployee()) {
                    $usual[$table->getId()] = $row->getEmployee()->getName();
                }
            }
            $people = [];
            foreach ($team as $e) {
                $people[] = ['id' => $e->getId(), 'name' => $e->getName(), 'role' => $e->getRole(), 'waits' => self::waits($e) || self::servesToday($day, $e),
                    'state' => self::state($day, $service, $e), 'hours' => self::hours($day, $e), 'leave' => isset($day['leave'][$e->getId()])];
            }
            $out[] = ['key' => $service, 'start' => Shift::hhmm($start), 'end' => Shift::hhmm($end), 'current' => $service === $current, 'planned' => $day['planned'],
                'people' => $people, 'assigned' => (object) $assigned, 'usual' => (object) $usual];
        }

        return $out;
    }

    /**
     * Personnes à proposer au service en cours (dessin du plan, anciennes versions de l'application).
     *
     * @param list<array<string, mixed>> $services voir services()
     * @param list<?int>                 $now      serveurs des tables en ce moment
     *
     * @return list<array{id: int, name: string, role: ?string, waits: bool}>
     */
    public static function choices(array $services, array $now): array
    {
        foreach ($services as $s) {
            if (!$s['current']) {
                continue;
            }
            $has = [...array_values((array) $s['assigned']), ...$now];
            $working = array_filter($s['people'], static fn (array $p) => \in_array($p['state'], [self::PLANNED, self::OPEN], true));
            $shown = array_filter($s['people'], static fn (array $p) => \in_array($p['state'], [self::PLANNED, self::OPEN], true)
                || \in_array($p['id'], $has, true) || ([] === $working && self::FREE === $p['state']));

            return array_map(static fn (array $p) => ['id' => $p['id'], 'name' => $p['name'], 'role' => $p['role'], 'waits' => $p['waits']], array_values($shown));
        }

        return [];
    }

    /** Donne la table à cette personne pour un service (null : celui en cours). Les ventes déjà faites ne changent pas. */
    public function assign(DiningTable $table, ?Employee $employee, ?string $service = null, ?\DateTimeImmutable $at = null): void
    {
        [$day, $minute] = $this->moment($table->getCafe(), $at);
        $service ??= self::serviceAt($day['windows'], $minute);
        if (!isset($day['windows'][$service])) {
            throw new BusinessRuleException(['Ce service n\'existe plus : rouvrez la page.']);
        }
        if (null !== $employee) {
            $this->assertWorks($day, $service, $employee);
        }
        $rows = $this->rowsOf($table);
        $row = $rows[$service] ?? new TableServer($table, $service);
        $row->assign($employee, $day['date']);
        $this->em->persist($row);
        $this->rows[$table->getCafe()->getId()][$table->getId()][$service] = $row;
    }

    /** Déjà affectée à cette table, à un service ou un autre */
    public function knows(DiningTable $table, Employee $employee): bool
    {
        foreach ($this->rowsOf($table) as $row) {
            if ($row->getEmployee() === $employee) {
                return true;
            }
        }

        return false;
    }

    /** Table retirée : elle reviendra sans serveur. */
    public function release(DiningTable $table): void
    {
        foreach ($this->rowsOf($table) as $row) {
            $this->em->remove($row);
        }
        $this->rows[$table->getCafe()->getId()][$table->getId()] = [];
    }

    /** @param Day $day */
    private function assertWorks(array $day, string $service, Employee $employee): void
    {
        $state = self::state($day, $service, $employee);
        if (self::BUSY === $state) {
            throw new BusinessRuleException([sprintf('%s travaille aujourd\'hui (%s), pas à ce service. Si son horaire a changé, corrigez d\'abord le planning.', $employee->getName(), self::hours($day, $employee))]);
        }
        if (self::AWAY === $state) {
            throw new BusinessRuleException([sprintf('%s ne travaille pas aujourd\'hui (congé ou absence) : choisissez une autre personne.', $employee->getName())]);
        }
    }

    /**
     * @param Day  $day
     * @param ?int $minute instant précis ; null : le service en général
     */
    private function serverFor(DiningTable $table, array $day, string $service, ?int $minute = null): ?Employee
    {
        $rows = $this->rowsOf($table);
        if (isset($rows[$service])) {
            $e = $rows[$service]->getEmployee();
            if (null === $e) {
                return null;
            }
            $state = self::state($day, $service, $e);
            if (\in_array($state, [self::PLANNED, self::OPEN], true) || (self::FREE === $state && $rows[$service]->getAssignedOn()?->format('Y-m-d') === $day['date']->format('Y-m-d'))) {
                return $e;
            }
        }
        // Rien pour ce service : l'affectation d'un autre, si cette personne est là (la plus récente dans la journée d'abord)
        $before = array_slice(array_keys($day['windows']), 0, (int) array_search($service, array_keys($day['windows']), true));
        foreach (array_unique([...array_reverse($before), ...array_keys($day['windows']), TableServer::ALL_DAY]) as $other) {
            $e = $other === $service ? null : ($rows[$other] ?? null)?->getEmployee();
            if (null === $e) {
                continue;
            }
            $state = self::state($day, $service, $e);
            if (self::OPEN === $state || self::PLANNED === $state && (null === $minute || TableServer::ALL_DAY === $other) || (null !== $minute && self::onDuty($day, $e, $minute))) {
                return $e;
            }
        }

        return null;
    }

    /** @param Day $day */
    private static function state(array $day, string $service, Employee $e): string
    {
        $all = $day['shifts'][$e->getId()] ?? [];
        $shifts = self::present($all);
        if (isset($day['leave'][$e->getId()]) || ([] !== $all && [] === $shifts)) {
            return self::AWAY;
        }
        if ([] === $shifts) {
            return $day['planned'] ? self::FREE : self::OPEN;
        }
        foreach ($shifts as $s) {
            if (\in_array($service, self::servicesOf($day['windows'], $s), true)) {
                return self::PLANNED;
            }
        }

        return self::BUSY;
    }

    /**
     * Services couverts par un horaire. Un horaire à cheval (11 h – 19 h) peut en couvrir deux ;
     * une demi-heure de débordement ne suffit pas.
     *
     * @param array<string, array{int, int}> $windows
     *
     * @return list<string>
     */
    private static function servicesOf(array $windows, Shift $s): array
    {
        $out = [];
        foreach ($windows as $service => [$start, $end]) {
            $shared = min($end, $s->plannedEnd()) - max($start, $s->getStartMinute());
            if ($shared > 0 && ($shared >= self::SHARED_MINUTES || 2 * $shared >= $s->durationMinutes())) {
                $out[] = $service;
            }
        }

        // Horaire entre deux services, ou à peine dans l'un : le service en cours à son milieu
        return [] !== $out ? $out : [self::serviceAt($windows, $s->getStartMinute() + intdiv($s->durationMinutes(), 2))];
    }

    /** @param Day $day */
    private static function onDuty(array $day, Employee $e, int $minute): bool
    {
        if (isset($day['leave'][$e->getId()])) {
            return false;
        }
        foreach (self::present($day['shifts'][$e->getId()] ?? []) as $s) {
            if ($minute >= $s->getStartMinute() && $minute < $s->plannedEnd()) {
                return true;
            }
        }

        return false;
    }

    /**
     * @param list<Shift> $shifts
     *
     * @return list<Shift>
     */
    private static function present(array $shifts): array
    {
        return array_values(array_filter($shifts, static fn (Shift $s) => 'absent' !== $s->getAttendance()));
    }

    /** @param Day $day */
    private static function hours(array $day, Employee $e): ?string
    {
        $shifts = $day['shifts'][$e->getId()] ?? [];

        return [] === $shifts ? null : implode(', ', array_map(static fn (Shift $s) => Shift::hhmm($s->getStartMinute()).' – '.Shift::hhmm($s->getEndMinute()), $shifts));
    }

    /**
     * Service en cours : le dernier commencé ; avant l'ouverture, le premier.
     *
     * @param array<string, array{int, int}> $windows dans l'ordre de la journée
     */
    private static function serviceAt(array $windows, int $minute): string
    {
        $current = (string) array_key_first($windows);
        foreach ($windows as $service => [$start]) {
            if ($minute >= $start) {
                $current = $service;
            }
        }

        return $current;
    }

    /** @return array{Day, int} journée de service, et minutes depuis son minuit */
    private function moment(Cafe $cafe, ?\DateTimeImmutable $at): array
    {
        $at ??= new \DateTimeImmutable();
        $date = $cafe->businessDay($at);
        $minute = (int) $date->diff($at->setTime(0, 0))->days * 1440 + (int) $at->format('G') * 60 + (int) $at->format('i');
        $day = $this->day($cafe, $date);
        // Journée de vente qui change à minuit, mais service de la veille pas encore fini
        if ($minute < reset($day['windows'])[0]) {
            $before = $this->day($cafe, $date->modify('-1 day'));
            $end = max(array_column($before['windows'], 1));
            foreach (array_merge([], ...array_values($before['shifts'])) as $s) {
                $end = max($end, $s->plannedEnd());
            }
            if ($end > $minute + 1440) {
                return [$before, $minute + 1440];
            }
        }

        return [$day, $minute];
    }

    /** @return Day */
    private function day(Cafe $cafe, \DateTimeImmutable $date): array
    {
        $key = $cafe->getId().'|'.$date->format('Y-m-d');
        if (isset($this->days[$key])) {
            return $this->days[$key];
        }
        $rules = $this->em->getRepository(PlanningRules::class)->findOneBy(['cafe' => $cafe]) ?? new PlanningRules($cafe);
        $windows = [];
        foreach ($rules->shiftsOn($date) ?: PlanningRules::defaults() as $s) {
            $start = self::minutes($s['start']);
            $end = self::minutes($s['end']);
            $end += $end <= $start ? 1440 : 0;
            $known = $windows[$s['kind']] ?? [$start, $end];
            $windows[$s['kind']] = [min($known[0], $start), max($known[1], $end)];
        }
        uasort($windows, static fn (array $a, array $b) => $a <=> $b);

        $shifts = $leave = [];
        $waiter = false;
        $rows = $this->em->createQueryBuilder()->select('s', 'e')->from(Shift::class, 's')->join('s.employee', 'e')
            ->where('s.cafe = :c AND s.date = :d AND e.active = true')->setParameter('c', $cafe)->setParameter('d', $date, 'date_immutable')
            ->orderBy('s.startMinute')->getQuery()->getResult();
        foreach ($rows as $s) {
            $shifts[$s->getEmployee()->getId()][] = $s;
            $waiter = $waiter || self::waits($s->getEmployee()) || self::isWaiting($s->getPost());
        }
        $requests = $this->em->createQueryBuilder()->select('IDENTITY(r.employee) AS id')->from(StaffRequest::class, 'r')
            ->where('r.cafe = :c AND r.employee IS NOT NULL AND r.status = :s AND r.kind IN (:k) AND r.startDate <= :d AND r.endDate >= :d')
            ->setParameter('c', $cafe)->setParameter('s', StaffRequest::APPROVED)->setParameter('k', [StaffRequest::LEAVE, StaffRequest::UNPAID, StaffRequest::SICK])
            ->setParameter('d', $date, 'date_immutable')->getQuery()->getArrayResult();
        foreach ($requests as $r) {
            $leave[(int) $r['id']] = true;
        }

        // Seule la cuisine au planning : il ne dit rien de la salle, sauf si l'équipe n'a aucun serveur
        $planned = $waiter || ([] !== $rows && [] === array_filter($this->team($cafe), self::waits(...)));

        return $this->days[$key] = ['date' => $date, 'windows' => $windows, 'shifts' => $shifts, 'leave' => $leave, 'planned' => $planned];
    }

    /** @return list<Employee> équipe en activité, les serveurs d'abord */
    private function team(Cafe $cafe): array
    {
        $team = $this->em->getRepository(Employee::class)->findBy(['cafe' => $cafe, 'active' => true], ['name' => 'ASC']);
        usort($team, static fn (Employee $a, Employee $b) => self::waits($b) <=> self::waits($a));

        return $team;
    }

    private static function waits(Employee $e): bool
    {
        return self::isWaiting($e->getRole().' '.implode(' ', $e->getPosts()));
    }

    private static function isWaiting(?string $post): bool
    {
        return 1 === preg_match('/serv|salle/i', (string) $post);
    }

    /** @param Day $day */
    private static function servesToday(array $day, Employee $e): bool
    {
        foreach ($day['shifts'][$e->getId()] ?? [] as $s) {
            if (self::isWaiting($s->getPost())) {
                return true;
            }
        }

        return false;
    }

    private static function minutes(string $clock): int
    {
        [$h, $m] = explode(':', $clock);

        return (int) $h * 60 + (int) $m;
    }

    /** @return array<string, TableServer> */
    private function rowsOf(DiningTable $table): array
    {
        $cafe = $table->getCafe();
        if (!isset($this->rows[$cafe->getId()])) {
            $this->rows[$cafe->getId()] = [];
            $rows = $this->em->createQueryBuilder()->select('r', 'e')->from(TableServer::class, 'r')->join('r.diningTable', 't')->leftJoin('r.employee', 'e')
                ->where('t.cafe = :c')->setParameter('c', $cafe)->getQuery()->getResult();
            foreach ($rows as $row) {
                $this->rows[$cafe->getId()][$row->getDiningTable()->getId()][$row->getService()] = $row;
            }
        }

        return $this->rows[$cafe->getId()][$table->getId() ?? 0] ?? [];
    }
}
