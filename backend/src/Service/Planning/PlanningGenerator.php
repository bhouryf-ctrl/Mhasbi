<?php

namespace App\Service\Planning;

use App\Entity\Employee;
use App\Entity\PlanningRules;
use App\Entity\Shift;

/**
 * Génère le planning d'un mois à partir des règles de gestion et de la situation de chacun.
 *
 * Jour après jour et service après service, chaque place est donnée à la personne la mieux placée :
 *  1. règles obligatoires : un service par jour, repos minimum entre deux services, heures maximales
 *     par semaine, jours de repos par semaine ;
 *  2. puis, au mieux : préférence matin / après-midi / soir, jours de repos souhaités, pas de
 *     fermeture tard ni d'ouverture tôt pour qui habite loin, soirées et dimanches allégés pour
 *     les parents, heures du contrat, répartition équitable des soirées et des week-ends.
 * Ce qui n'a pas pu être respecté est signalé.
 */
final class PlanningGenerator
{
    private const DAYS = ['', 'lun.', 'mar.', 'mer.', 'jeu.', 'ven.', 'sam.', 'dim.'];
    private const KINDS = ['morning' => 'le matin', 'afternoon' => 'l\'après-midi', 'evening' => 'le soir'];

    /**
     * @param list<Employee> $employees salariés actifs
     * @param list<Shift>    $kept      services existants conservés autour du mois (repos, heures de la semaine)
     *
     * @return array{shifts: list<array{employee: Employee, date: \DateTimeImmutable, start: int, end: int, label: string}>, warnings: list<string>, unfilled: int, stats: list<array<string, mixed>>}
     */
    public function generate(PlanningRules $rules, array $employees, string $month, array $kept = [], ?\DateTimeImmutable $from = null): array
    {
        $first = new \DateTimeImmutable($month.'-01');
        $end = $first->modify('+1 month');
        $first = max($first, $from ?? $first);
        // Un service avec des postes devient un modèle par poste : chaque place a son poste.
        // Une période spéciale (Ramadan…) garde les services et les effectifs, avec ses propres heures.
        $templatesFor = static function (array $shifts): array {
            $templates = [];
            foreach ($shifts as $shift) {
                foreach ([] === ($shift['posts'] ?? []) ? [null] : $shift['posts'] as $post) {
                    $templates[] = self::template(null === $post ? $shift : ['post' => $post['name'], 'staff' => $post['staff']] + $shift);
                }
            }
            usort($templates, static fn ($a, $b) => $a['start'] <=> $b['start']);

            return $templates;
        };
        $cache = [];

        // Occupation de chacun : intervalles en minutes absolues, minutes par semaine, jours travaillés par semaine
        $state = [];
        foreach ($employees as $e) {
            $state[$e->getId()] = ['spans' => [], 'week' => [], 'days' => [], 'month' => 0, 'shifts' => 0, 'evenings' => 0, 'weekends' => 0, 'misses' => []];
        }
        foreach ($kept as $shift) {
            $id = $shift->getEmployee()->getId();
            if (isset($state[$id])) {
                $this->book($state[$id], $shift->getDate(), $shift->getStartMinute(), $shift->durationMinutes(), 'other', false);
            }
        }

        // Places à pourvoir, semaine par semaine ; dans une semaine, les jours les plus chargés d'abord
        // (sinon les week-ends, en fin de semaine, trouvent tout le monde à court de jours)
        $slots = [];
        for ($day = $first; $day < $end; $day = $day->modify('+1 day')) {
            $weekday = (int) $day->format('N');
            $key = $rules->periodOn($day)['from'] ?? '';
            $templates = $cache[$key] ??= $templatesFor($rules->shiftsOn($day));
            $load = array_sum(array_map(static fn ($t) => $t['staff'][$weekday - 1] ?? 0, $templates));
            foreach ($templates as $t) {
                for ($k = 0; $k < ($t['staff'][$weekday - 1] ?? 0); ++$k) {
                    $slots[] = ['day' => $day, 't' => $t, 'week' => $day->format('o-W'), 'load' => $load];
                }
            }
        }
        usort($slots, static fn ($a, $b) => [$a['week'], -$a['load'], $a['day'], $a['t']['start']] <=> [$b['week'], -$b['load'], $b['day'], $b['t']['start']]);

        /** @var array<int, list<array{day: \DateTimeImmutable, t: array, misses: list<string>}>> $assigned */
        $assigned = [];
        $unfilledSlots = [];
        foreach ($slots as $slot) {
            $best = $this->best($rules, $employees, $state, $slot);
            if (null === $best) {
                $unfilledSlots[] = $slot;
                continue;
            }
            $this->assign($state, $assigned, $best[0], $slot, $best[1]);
        }

        // Réparation : une place vide peut être prise par X si une de ses autres places est reprise par Y
        foreach ($unfilledSlots as $i => $slot) {
            if ($this->repair($rules, $employees, $state, $assigned, $kept, $slot)) {
                unset($unfilledSlots[$i]);
            }
        }

        $this->improve($rules, $employees, $state, $assigned, $kept);

        $result = [];
        foreach ($employees as $e) {
            foreach ($assigned[$e->getId()] ?? [] as $a) {
                $result[] = ['employee' => $e, 'date' => $a['day'], 'start' => $a['t']['start'], 'end' => ($a['t']['start'] + $a['t']['duration']) % 1440, 'label' => $a['t']['label'], 'post' => $a['t']['post']];
                foreach ($a['misses'] as $miss) {
                    $state[$e->getId()]['misses'][$miss] = ($state[$e->getId()]['misses'][$miss] ?? 0) + 1;
                }
            }
        }
        usort($result, static fn ($a, $b) => [$a['date'], $a['start']] <=> [$b['date'], $b['start']]);
        usort($unfilledSlots, static fn ($a, $b) => [$a['day'], $a['t']['start']] <=> [$b['day'], $b['t']['start']]);
        $warnings = [];
        foreach ($unfilledSlots as $slot) {
            $warnings[] = sprintf('%s %s · %s : il manque une personne.', self::DAYS[(int) $slot['day']->format('N')], $slot['day']->format('j/m'), $slot['t']['label'].(null === $slot['t']['post'] ? '' : ' · '.$slot['t']['post']));
        }
        $unfilled = \count($unfilledSlots);

        $stats = [];
        foreach ($employees as $e) {
            $s = $state[$e->getId()];
            foreach ($s['misses'] as $miss => $count) {
                $warnings[] = $e->getName().' : '.self::describe($miss, $count, $e);
            }
            $stats[] = [
                'employeeId' => $e->getId(), 'name' => $e->getName(), 'minutes' => $s['month'], 'shifts' => $s['shifts'],
                'evenings' => $s['evenings'], 'weekends' => $s['weekends'], 'exceptions' => array_sum($s['misses']),
            ];
        }

        return ['shifts' => $result, 'warnings' => $warnings, 'unfilled' => $unfilled, 'stats' => $stats];
    }

    /** @return array{0: Employee, 1: list<string>}|null */
    private function best(PlanningRules $rules, array $employees, array $state, array $slot, ?Employee $except = null): ?array
    {
        $best = null;
        foreach ($employees as $e) {
            if ($e === $except) {
                continue;
            }
            $score = $this->score($rules, $e, $state[$e->getId()], $slot['day'], $slot['t']);
            if (null !== $score && (null === $best || $score[0] < $best[1])) {
                $best = [$e, $score[0], $score[1]];
            }
        }

        return null === $best ? null : [$best[0], $best[2]];
    }

    private function assign(array &$state, array &$assigned, Employee $e, array $slot, array $misses): void
    {
        $this->book($state[$e->getId()], $slot['day'], $slot['t']['start'], $slot['t']['duration'], $slot['t']['kind'], true);
        $assigned[$e->getId()][] = ['day' => $slot['day'], 't' => $slot['t'], 'misses' => $misses];
    }

    /** Occupation d'un salarié recalculée à partir de ses services. */
    private function rebuild(Employee $e, array $assignments, array $kept): array
    {
        $s = ['spans' => [], 'week' => [], 'days' => [], 'month' => 0, 'shifts' => 0, 'evenings' => 0, 'weekends' => 0, 'misses' => []];
        foreach ($kept as $shift) {
            if ($shift->getEmployee() === $e) {
                $this->book($s, $shift->getDate(), $shift->getStartMinute(), $shift->durationMinutes(), 'other', false);
            }
        }
        foreach ($assignments as $a) {
            $this->book($s, $a['day'], $a['t']['start'], $a['t']['duration'], $a['t']['kind'], true);
        }

        return $s;
    }

    private function repair(PlanningRules $rules, array $employees, array &$state, array &$assigned, array $kept, array $slot): bool
    {
        foreach ($employees as $x) {
            $xid = $x->getId();
            foreach ($assigned[$xid] ?? [] as $k => $given) {
                // X lâche cette place…
                $others = $assigned[$xid];
                unset($others[$k]);
                $freed = $this->rebuild($x, $others, $kept);
                $forX = $this->score($rules, $x, $freed, $slot['day'], $slot['t']);
                if (null === $forX) {
                    continue;
                }
                // …reprise par quelqu'un d'autre
                $trial = $state;
                $trial[$xid] = $freed;
                $this->book($trial[$xid], $slot['day'], $slot['t']['start'], $slot['t']['duration'], $slot['t']['kind'], true);
                $y = $this->best($rules, $employees, $trial, ['day' => $given['day'], 't' => $given['t']], $x);
                if (null === $y) {
                    continue;
                }
                $assigned[$xid] = array_values($others);
                $state = $trial;
                $assigned[$xid][] = ['day' => $slot['day'], 't' => $slot['t'], 'misses' => $forX[1]];
                $this->assign($state, $assigned, $y[0], ['day' => $given['day'], 't' => $given['t']], $y[1]);

                return true;
            }
        }

        return false;
    }

    /** @return array{0: float, 1: list<string>}|null null si une règle obligatoire l'interdit */
    private function score(PlanningRules $rules, Employee $e, array $s, \DateTimeImmutable $day, array $t): ?array
    {
        $date = $day->format('Y-m-d');
        $week = $day->format('o-W');
        $weekday = (int) $day->format('N');
        $start = self::absolute($day, $t['start']);
        $end = $start + $t['duration'];
        $rest = $rules->getMinRestHours() * 60;

        // Règles obligatoires
        if (isset($s['days'][$date]) || !$e->canHold($t['post'])) {
            return null;
        }
        foreach ($s['spans'] as [$a, $b]) {
            if ($start < $b + $rest && $a < $end + $rest) {
                return null;
            }
        }
        $weekMinutes = $s['week'][$week] ?? 0;
        // Horaire du contrat (sinon le plafond du café) : jamais dépassé par le planning automatique
        $cap = min($rules->getMaxWeeklyHours(), $e->getWeeklyHours() ?? \PHP_INT_MAX) * 60;
        if ($weekMinutes + $t['duration'] > $cap) {
            return null;
        }
        // Repos hebdomadaire : au moins un jour par semaine, quel que soit le réglage
        $daysThisWeek = \count(array_filter(array_keys($s['days']), static fn ($d) => (new \DateTimeImmutable($d))->format('o-W') === $week));
        if ($daysThisWeek >= 7 - max(1, $rules->getRestDaysPerWeek())) {
            return null;
        }

        [$score, $misses] = $this->soft($e, $day, $t);
        // Sans poste indiqué, la personne peut tout faire ; on préfère celles dont c'est le poste
        if (null !== $t['post'] && [] === $e->getPosts()) {
            $score += 15;
        }
        // Heures du contrat : on remplit d'abord ceux qui en sont loin
        $target = ($e->getWeeklyHours() ?? $rules->getMaxWeeklyHours()) * 60;
        $score += 40 * $weekMinutes / max(1, $target);
        if (null !== $e->getWeeklyHours() && $weekMinutes + $t['duration'] > $target) {
            $score += 80;
            $misses[] = 'overtime';
        }
        // Équité des soirées et des week-ends
        if ('evening' === $t['kind']) {
            $score += 4 * $s['evenings'];
        }
        if ($weekday >= 6) {
            $score += 4 * $s['weekends'];
        }
        $score += $s['month'] / 600 + $e->getId() / 1e6;

        return [$score, $misses];
    }

    /** Pénalité liée à la situation et aux préférences de la personne pour ce service. */
    private function soft(Employee $e, \DateTimeImmutable $day, array $t): array
    {
        $weekday = (int) $day->format('N');
        $score = 0.0;
        $misses = [];
        if ('any' !== $e->getPreferredShift() && $e->getPreferredShift() !== $t['kind']) {
            $score += 30;
            $misses[] = 'preference';
        }
        if (\in_array($weekday, $e->getRestDays(), true)) {
            $score += 60;
            $misses[] = 'restDay';
        }
        if ($e->livesFar() && ($t['start'] < 7 * 60 || $t['start'] + $t['duration'] > 22 * 60)) {
            $score += 40;
            $misses[] = 'far';
        }
        if ($e->getChildren() > 0) {
            $score += ('evening' === $t['kind'] ? 12 * min($e->getChildren(), 3) : 0) + (7 === $weekday ? 10 : 0);
        }

        return [$score, $misses];
    }

    /**
     * Amélioration : deux personnes échangent leurs services quand cela respecte mieux
     * les préférences de chacun, sans enfreindre les règles obligatoires.
     */
    private function improve(PlanningRules $rules, array $employees, array &$state, array &$assigned, array $kept): void
    {
        for ($pass = 0; $pass < 4; ++$pass) {
            $changed = false;
            foreach ($employees as $x) {
                foreach ($employees as $y) {
                    if ($x->getId() >= $y->getId()) {
                        continue;
                    }
                    foreach (array_keys($assigned[$x->getId()] ?? []) as $i) {
                        foreach (array_keys($assigned[$y->getId()] ?? []) as $j) {
                            $a = $assigned[$x->getId()][$i];
                            $b = $assigned[$y->getId()][$j];
                            // Même semaine et même durée : les heures de chacun ne bougent pas ; chacun sait tenir le poste de l'autre
                            if (!$x->canHold($b['t']['post']) || !$y->canHold($a['t']['post']) || ($a['t'] === $b['t'] && $a['day'] == $b['day']) || $a['day']->format('o-W') !== $b['day']->format('o-W') || $a['t']['duration'] !== $b['t']['duration']) {
                                continue;
                            }
                            $before = $this->soft($x, $a['day'], $a['t'])[0] + $this->soft($y, $b['day'], $b['t'])[0];
                            [$px, $mx] = $this->soft($x, $b['day'], $b['t']);
                            [$py, $my] = $this->soft($y, $a['day'], $a['t']);
                            if ($px + $py >= $before - 0.5) {
                                continue;
                            }
                            // Faisable ? on retire les deux services puis on teste chacun à sa nouvelle place
                            $restX = $assigned[$x->getId()];
                            unset($restX[$i]);
                            $restY = $assigned[$y->getId()];
                            unset($restY[$j]);
                            $sx = $this->rebuild($x, $restX, $kept);
                            $sy = $this->rebuild($y, $restY, $kept);
                            if (null === $this->score($rules, $x, $sx, $b['day'], $b['t']) || null === $this->score($rules, $y, $sy, $a['day'], $a['t'])) {
                                continue;
                            }
                            $restX[$i] = ['day' => $b['day'], 't' => $b['t'], 'misses' => $mx];
                            $restY[$j] = ['day' => $a['day'], 't' => $a['t'], 'misses' => $my];
                            $assigned[$x->getId()] = $restX;
                            $assigned[$y->getId()] = $restY;
                            $state[$x->getId()] = $this->rebuild($x, $restX, $kept);
                            $state[$y->getId()] = $this->rebuild($y, $restY, $kept);
                            $changed = true;
                        }
                    }
                }
            }
            if (!$changed) {
                return;
            }
        }
    }

    private function book(array &$s, \DateTimeImmutable $day, int $start, int $duration, string $kind, bool $generated): void
    {
        $a = self::absolute($day, $start);
        $s['spans'][] = [$a, $a + $duration];
        $s['days'][$day->format('Y-m-d')] = true;
        $week = $day->format('o-W');
        $s['week'][$week] = ($s['week'][$week] ?? 0) + $duration;
        if ($generated) {
            $s['month'] += $duration;
            ++$s['shifts'];
            $s['evenings'] += 'evening' === $kind ? 1 : 0;
            $s['weekends'] += (int) $day->format('N') >= 6 ? 1 : 0;
        }
    }

    private static function absolute(\DateTimeImmutable $day, int $minute): int
    {
        return intdiv($day->setTime(0, 0)->getTimestamp(), 60) + $minute;
    }

    private static function template(array $t): array
    {
        $start = self::minutes($t['start']);
        $end = self::minutes($t['end']);

        return ['label' => $t['label'], 'post' => $t['post'] ?? null, 'kind' => $t['kind'], 'staff' => $t['staff'], 'start' => $start, 'duration' => (($end - $start + 1440) % 1440) ?: 1440];
    }

    public static function minutes(string $clock): int
    {
        [$h, $m] = array_map('intval', explode(':', $clock));

        return $h * 60 + $m;
    }

    private static function describe(string $miss, int $count, Employee $e): string
    {
        $times = $count > 1 ? "$count fois" : 'une fois';

        return match ($miss) {
            'preference' => sprintf('travaille %s en dehors de sa préférence (%s), faute de remplaçant.', $times, self::KINDS[$e->getPreferredShift()] ?? ''),
            'restDay' => sprintf('travaille %s un jour de repos souhaité.', $times),
            'far' => sprintf('habite loin mais ouvre tôt ou ferme tard %s.', $times),
            'overtime' => sprintf('dépasse %s les heures de son contrat sur la semaine.', $times),
            default => $miss,
        };
    }
}
