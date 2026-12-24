<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\Article;
use App\Entity\RegisterTicket;
use App\Entity\SaleLine;
use App\Entity\TableOrder;
use App\Enum\OrderStatus;
use App\Service\Analytics\MenuMatrix;
use App\Entity\Shift;
use App\Entity\TeamGoal;
use App\Entity\User;
use App\Enum\DocumentStatus;
use App\Exception\BusinessRuleException;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\Routing\Attribute\Route;

/**
 * Objectifs de l'équipe : l'analyse des ventes propose, le gérant ou le propriétaire corrige et valide,
 * les serveurs voient l'objectif du jour et de la semaine avec ce qui est déjà vendu.
 */
final class TeamGoalController extends ApiController
{
    /** Semaines regardées pour proposer un objectif */
    private const WEEKS = 4;

    /** Objectifs validés du jour (?date=) et de sa semaine, avec la progression. Pour toute l'équipe. */
    #[Route('/api/team-goals', methods: ['GET'])]
    public function current(Request $request): JsonResponse
    {
        $day = Payload::fromArray($request->query->all())->date('date') ?? $this->cafe()->businessDay();
        $repo = $this->em->getRepository(TeamGoal::class);
        $dayGoal = $repo->findOneBy(['cafe' => $this->cafe(), 'period' => 'day', 'startsOn' => $day]);
        $weekGoal = $repo->findOneBy(['cafe' => $this->cafe(), 'period' => 'week', 'startsOn' => self::monday($day)]);

        return $this->json([
            'date' => $day->format('Y-m-d'),
            'day' => null === $dayGoal ? null : $this->view($dayGoal, $day),
            'week' => null === $weekGoal ? null : $this->view($weekGoal, $day),
        ]);
    }

    /**
     * Proposition de l'analyse (?period=day|week&date=) : moyenne des mêmes jours, ou des semaines complètes,
     * sur les 4 dernières semaines ; plus l'objectif déjà validé s'il existe.
     */
    #[Route('/api/team-goals/suggest', methods: ['GET'])]
    public function suggest(Request $request, MenuMatrix $matrix): JsonResponse
    {
        $q = Payload::fromArray($request->query->all());
        $period = self::period($q->string('period', 'day'));
        $start = self::start($period, $q->date('date') ?? $this->cafe()->businessDay());
        // Le Ramadan change les ventes : un jour de Ramadan se compare à des jours de Ramadan
        // (ceux déjà passés cette année, sinon ceux de l'an dernier), un jour normal à des jours hors Ramadan.
        $ramadan = \App\Service\Analytics\TunisianCalendar::isRamadan($start);
        $ranges = [];
        for ($k = 1; $k <= 3 * self::WEEKS && \count($ranges) < self::WEEKS; ++$k) {
            $from = $start->modify(sprintf('-%d days', 7 * $k));
            if (\App\Service\Analytics\TunisianCalendar::isRamadan($from) === $ramadan) {
                $ranges[] = [$from, 'week' === $period ? $from->modify('+6 days') : $from];
            }
        }
        $lastYear = false;
        if ($ramadan && 'day' === $period && \count($ranges) < 2) {
            foreach (\App\Service\Analytics\TunisianCalendar::lastRamadanSameWeekday($start, self::WEEKS - \count($ranges)) as $d) {
                $ranges[] = [$d, $d];
                $lastYear = true;
            }
        }
        $sums = [];
        $seen = [];
        $money = [];
        $revenues = [];
        $history = [];
        $dates = [];
        foreach ($ranges as [$from, $to]) {
            [$sold, $revenue, $amounts] = $this->sold($from, $to);
            // Jour fermé ou sans ventes : ni dans la moyenne, ni dans l'historique
            if ([] === $sold) {
                continue;
            }
            $dates[] = $from->format('Y-m-d');
            $history[] = $sold;
            $revenues[] = $revenue;
            foreach ($sold as $name => $qty) {
                $sums[$name] = ($sums[$name] ?? 0) + $qty;
                $seen[$name] = ($seen[$name] ?? 0) + 1;
                $money[$name] = ($money[$name] ?? 0) + ($amounts[$name] ?? 0);
            }
        }
        $periods = \count($revenues);
        $end = 'week' === $period ? $start->modify('+6 days') : $start;
        [$now] = $this->sold($start, $end);
        foreach ($this->live($start, $end)[0] as $name => $qty) {
            $now[$name] = ($now[$name] ?? 0) + $qty;
        }
        $totalMoney = max(1, array_sum($money));
        $items = [];
        foreach ($sums as $name => $sum) {
            $target = (int) round($sum / max(1, $periods));
            if ($target > 0 && 2 * $seen[$name] >= $periods) {
                $items[] = [
                    'name' => $name, 'target' => $target,
                    'share' => round(($money[$name] ?? 0) / $totalMoney * 100, 1),
                    'history' => array_map(static fn ($h) => $h[$name] ?? 0, $history),
                    'soldNow' => (int) ($now[$name] ?? 0),
                ];
            }
        }
        // Produits pertinents : ceux qui font l'essentiel des ventes (70 % du chiffre, 8 au plus) ; les autres sont à part
        usort($items, static fn ($a, $b) => $b['share'] <=> $a['share'] ?: $b['target'] <=> $a['target']);
        $covered = 0.0;
        foreach ($items as $i => &$it) {
            $it['rank'] = $i + 1;
            $it['relevant'] = $i < 8 && ($covered < 70 || $i < 3);
            $covered += $it['share'];
        }
        unset($it);
        $existing = $this->em->getRepository(TeamGoal::class)->findOneBy(['cafe' => $this->cafe(), 'period' => $period, 'startsOn' => $start]);
        $revenueTarget = 0 === $periods ? null : (int) round(array_sum($revenues) / $periods);
        $raise = max(0, min(50, $q->int('raise', 10) ?? 10));

        return $this->json([
            'period' => $period,
            'startsOn' => $start->format('Y-m-d'),
            'endsOn' => ('week' === $period ? $start->modify('+6 days') : $start)->format('Y-m-d'),
            'basis' => 0 === $periods ? null : sprintf('Moyenne %s des %d dernières semaines%s.', 'week' === $period ? 'par semaine' : 'des mêmes jours', $periods,
                $ramadan ? ($lastYear ? ', pendant le Ramadan (avec ceux du Ramadan de l\'an dernier)' : ', pendant le Ramadan') : ''),
            'ramadan' => $ramadan,
            'suggested' => ['items' => array_values(array_filter($items, static fn ($i) => $i['relevant'])), 'revenueTarget' => $revenueTarget],
            'others' => array_values(array_filter($items, static fn ($i) => !$i['relevant'])),
            'historyDates' => $dates,
            // Ventes de chacun de ces jours (TTC), seulement pour qui voit l'argent
            'historyRevenues' => (fn () => $this->getUser() instanceof User && !$this->cafe()->showsMoneyTo($this->getUser()) ? null : $revenues)(),
            'rules' => ['coverage' => 70, 'max' => 8, 'min' => 3, 'minDaysShare' => 50],
            'raise' => $raise,
            'push' => $this->push($matrix, $revenueTarget, $raise, $items),
            'servers' => array_values($this->servers($start, 'week' === $period ? $start->modify('+6 days') : $start)),
            'validated' => null === $existing ? null : $this->view($existing, $start),
        ]);
    }

    /** Valider : { period, date, items: [{ name, target }], revenueTarget?, note? } ; une liste vide retire l'objectif. */
    #[Route('/api/team-goals', methods: ['PUT'])]
    public function save(Request $request): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $period = self::period($in->string('period', 'day'));
        $start = self::start($period, $in->date('date') ?? $this->cafe()->businessDay());
        $items = [];
        foreach ($in->list('items') as $i => $r) {
            $name = trim((string) $r->string('name', null, 120));
            $target = $r->int('target');
            if ('' === $name || null === $target || $target < 0 || $target > 100_000) {
                throw new BusinessRuleException([sprintf('Ligne %d : un article et un objectif entre 0 et 100 000 sont attendus.', $i + 1)]);
            }
            if ($target > 0) {
                $items[] = ['name' => $name, 'target' => $target];
            }
        }
        $revenue = $in->int('revenueTarget');
        if (null !== $revenue && ($revenue < 0 || $revenue > 1_000_000_000)) {
            throw new BusinessRuleException(['Chiffre à atteindre invalide.']);
        }
        $repo = $this->em->getRepository(TeamGoal::class);
        $goal = $repo->findOneBy(['cafe' => $this->cafe(), 'period' => $period, 'startsOn' => $start]);
        if ([] === $items && null === $revenue) {
            if (null !== $goal) {
                $this->em->remove($goal);
                $this->em->flush();
            }

            return $this->json(['removed' => true]);
        }
        $goal ??= new TeamGoal($this->cafe(), $period, $start);
        $user = $this->getUser();
        $goal->validate($items, $revenue, $in->string('note', null, 200), $user instanceof User ? $user->getDisplayName() : '');
        $servers = $this->servers($start, $goal->getEndsOn());
        $goal->setShares($in->bool('split', false) && \count($servers) > 1 ? self::split($items, $servers) : null);
        $this->em->persist($goal);
        $this->em->flush();

        return $this->json($this->view($goal, $start));
    }

    private function view(TeamGoal $goal, \DateTimeImmutable $day): array
    {
        [$sold, $revenue] = $this->sold($goal->getStartsOn(), $goal->getEndsOn());
        [$live, $liveRevenue, $byPerson] = $this->live($goal->getStartsOn(), $goal->getEndsOn());
        foreach ($live as $name => $qty) {
            $sold[$name] = ($sold[$name] ?? 0) + $qty;
        }
        $revenue += $liveRevenue;
        $user = $this->getUser();
        $money = !$user instanceof User || $this->cafe()->showsMoneyTo($user);
        // Part de chacun : serveurs au planning ce jour-là (objectif du jour seulement)
        // Un serveur en coupure (midi et soir) a deux créneaux mais compte pour une personne
        $people = [];
        if ('day' === $goal->getPeriod()) {
            foreach ($this->em->getRepository(Shift::class)->findBy(['cafe' => $this->cafe(), 'date' => $goal->getStartsOn()]) as $s) {
                if (null !== $s->getPost() && 1 === preg_match('/serv|salle/i', $s->getPost())) {
                    $people[$s->getEmployee()->getId()] = true;
                }
            }
        }
        $servers = \count($people);
        $items = array_map(static function (array $i) use ($sold, $servers) {
            $done = (int) ($sold[$i['name']] ?? 0);

            return $i + ['sold' => $done, 'left' => max(0, $i['target'] - $done), 'progress' => $i['target'] > 0 ? min(100, (int) round($done / $i['target'] * 100)) : 100,
                'perServer' => $servers > 1 ? (int) ceil($i['target'] / $servers) : null];
        }, $goal->getItems());
        $shares = null;
        if (null !== $goal->getShares()) {
            $me = $user instanceof User ? $user->getEmployee()?->getId() : null;
            $shares = array_map(static function (array $sh) use ($byPerson, $me) {
                $mine = $byPerson[$sh['employeeId']] ?? [];
                $rows = array_map(static fn ($i) => $i + ['sold' => min($i['target'], (int) ($mine[$i['name']] ?? 0))], $sh['items']);
                $t = array_sum(array_column($rows, 'target'));

                return ['items' => $rows, 'me' => $me === $sh['employeeId'],
                    'progress' => $t > 0 ? (int) round(array_sum(array_column($rows, 'sold')) / $t * 100) : null] + $sh;
            }, $goal->getShares());
            // Chacun voit d'abord sa part
            usort($shares, static fn ($a, $b) => $b['me'] <=> $a['me']);
        }
        $targets = array_sum(array_column($goal->getItems(), 'target'));
        $done = array_sum(array_map(static fn ($i) => min($i['sold'], $i['target']), $items));
        $end = $goal->getEndsOn();

        return [
            'id' => $goal->getId(),
            'period' => $goal->getPeriod(),
            'startsOn' => $goal->getStartsOn()->format('Y-m-d'),
            'endsOn' => $end->format('Y-m-d'),
            'daysLeft' => max(0, (int) $day->diff($end)->format('%r%a') + 1),
            'items' => $items,
            'progress' => $targets > 0 ? (int) round($done / $targets * 100) : null,
            'revenueTarget' => $money ? $goal->getRevenueTarget() : null,
            'revenueSold' => $money ? $revenue : null,
            'servers' => $servers,
            'shares' => $shares,
            'note' => $goal->getNote(),
            'validatedBy' => $goal->getValidatedBy(),
            'validatedAt' => $goal->getValidatedAt()->format(\DATE_ATOM),
        ];
    }

    /** @return array{0: array<string, int>, 1: int} quantités vendues par article (hors vente au poids) et ventes TTC */
    private function sold(\DateTimeImmutable $from, \DateTimeImmutable $to): array
    {
        $rows = $this->em->createQueryBuilder()
            ->select('COALESCE(a.name, l.label) AS name', 'SUM(l.quantity) AS qty', 'SUM(COALESCE(l.amount, 0)) AS amount', 'MAX(CASE WHEN a.soldByWeight = true THEN 1 ELSE 0 END) AS weighed')
            ->from(SaleLine::class, 'l')->join('l.closure', 'c')->leftJoin('l.article', 'a')
            ->where('c.cafe = :cafe AND c.status != :reading AND c.businessDate BETWEEN :from AND :to')
            ->setParameter('cafe', $this->cafe())->setParameter('reading', DocumentStatus::Reading)
            ->setParameter('from', $from)->setParameter('to', $to)
            ->groupBy('name')->getQuery()->getArrayResult();
        $sold = [];
        $revenue = 0;
        $amounts = [];
        foreach ($rows as $r) {
            $revenue += (int) $r['amount'];
            if (!(int) $r['weighed']) {
                $sold[(string) $r['name']] = (int) $r['qty'];
                $amounts[(string) $r['name']] = (int) $r['amount'];
            }
        }

        return [$sold, $revenue, $amounts];
    }

    /**
     * Articles à pousser pour atteindre l'objectif relevé de « raise » % : les plus rentables (vedettes et
     * rentables mais peu vendus), avec le nombre de ventes en plus pour combler l'écart, et les chiffres utilisés.
     *
     * @param list<array{name: string, target: int}> $items
     */
    private function push(MenuMatrix $matrix, ?int $revenueTarget, int $raise, array $items): array
    {
        if (null === $revenueTarget || $revenueTarget <= 0 || 0 === $raise) {
            return [];
        }
        $gap = (int) round($revenueTarget * $raise / 100);
        $m = $matrix->build($this->cafe(), $this->cafe()->businessDay(), 90);
        $rows = array_values(array_filter($m['articles'], static fn ($r) => \in_array($r['class'], ['star', 'puzzle'], true) && $r['margin'] > 0));
        usort($rows, static fn ($a, $b) => $b['margin'] <=> $a['margin']);
        $rows = \array_slice($rows, 0, 3);
        $usual = array_column($items, 'target', 'name');
        $out = [];
        foreach ($rows as $r) {
            $price = $this->em->find(Article::class, $r['articleId'])?->getSalePrice() ?? 0;
            if ($price <= 0) {
                continue;
            }
            $extra = max(1, (int) ceil($gap / \count($rows) / $price));
            $out[] = [
                'name' => $r['article'],
                'usual' => (int) ($usual[$r['article']] ?? 0),
                'extra' => $extra,
                'why' => 'star' === $r['class'] ? 'Vedette : très vendu et rentable.' : 'Rentable mais peu vendu : à proposer aux clients.',
                'basis' => [
                    ['label' => 'Écart à combler', 'value' => sprintf('%d %% de %s = %s', $raise, self::dt($revenueTarget), self::dt($gap))],
                    ['label' => 'Partagé sur', 'value' => sprintf('%d produits rentables', \count($rows))],
                    ['label' => 'Prix de vente', 'value' => self::dt($price)],
                    ['label' => 'Marge par vente', 'value' => self::dt((int) $r['margin'])],
                ],
            ];
        }

        return $out;
    }

    private static function dt(int $millimes): string
    {
        return number_format($millimes / 1000, 3, ',', ' ').' DT';
    }

    /** @return array<int, string> serveurs au planning sur la période (poste « serveur » ou « salle »), par fiche salarié */
    private function servers(\DateTimeImmutable $from, \DateTimeImmutable $to): array
    {
        $shifts = $this->em->createQueryBuilder()->select('s')->from(Shift::class, 's')
            ->where('s.cafe = :cafe AND s.date BETWEEN :from AND :to')
            ->setParameter('cafe', $this->cafe())->setParameter('from', $from)->setParameter('to', $to)
            ->getQuery()->getResult();
        $out = [];
        foreach ($shifts as $s) {
            if (null !== $s->getPost() && 1 === preg_match('/serv|salle/i', $s->getPost())) {
                $out[$s->getEmployee()->getId()] = $s->getEmployee()->getName();
            }
        }
        asort($out);

        return $out;
    }

    /**
     * Répartit chaque objectif entre les serveurs : la même part pour tous, et le reste donné au hasard,
     * pour que le total soit exact.
     *
     * @param list<array{name: string, target: int}> $items
     * @param array<int, string>                     $servers
     */
    private static function split(array $items, array $servers): array
    {
        $ids = array_keys($servers);
        $n = \count($ids);
        $shares = [];
        foreach ($ids as $id) {
            $shares[$id] = ['employeeId' => $id, 'name' => $servers[$id], 'items' => []];
        }
        foreach ($items as $item) {
            $base = intdiv($item['target'], $n);
            $lucky = $ids;
            shuffle($lucky);
            $lucky = \array_slice($lucky, 0, $item['target'] % $n);
            foreach ($ids as $id) {
                $t = $base + (\in_array($id, $lucky, true) ? 1 : 0);
                if ($t > 0) {
                    $shares[$id]['items'][] = ['name' => $item['name'], 'target' => $t];
                }
            }
        }

        return array_values($shares);
    }

    /**
     * Ventes pas encore comptées dans une fin de service (tickets de caisse, commandes à table), pour suivre
     * l'objectif pendant le service ; et ce que chaque serveur a vendu (tickets et commandes, clos ou non).
     *
     * @return array{0: array<string, int>, 1: int, 2: array<int, array<string, int>>}
     */
    private function live(\DateTimeImmutable $from, \DateTimeImmutable $to): array
    {
        $open = [];
        $revenue = 0;
        $byPerson = [];
        $names = [];
        $name = function (?int $articleId, string $label) use (&$names): string {
            if (null === $articleId) {
                return $label;
            }

            return $names[$articleId] ??= $this->em->find(Article::class, $articleId)?->getName() ?? $label;
        };
        $add = static function (?User $who, bool $closed, string $n, int $qty, int $amount) use (&$open, &$revenue, &$byPerson): void {
            if (!$closed) {
                $open[$n] = ($open[$n] ?? 0) + $qty;
                $revenue += $amount;
            }
            $emp = $who?->getEmployee()?->getId();
            if (null !== $emp) {
                $byPerson[$emp][$n] = ($byPerson[$emp][$n] ?? 0) + $qty;
            }
        };
        $tickets = $this->em->createQueryBuilder()->select('t')->from(RegisterTicket::class, 't')
            ->where('t.cafe = :cafe AND t.status = :paid AND t.businessDate BETWEEN :from AND :to')
            ->setParameter('cafe', $this->cafe())->setParameter('paid', RegisterTicket::PAID)
            ->setParameter('from', $from)->setParameter('to', $to)->getQuery()->getResult();
        foreach ($tickets as $t) {
            foreach ($t->getLines() as $l) {
                $add($t->getSeller(), null !== $t->getClosure(), $name($l['articleId'] ?? null, (string) $l['label']), (int) $l['quantity'], (int) $l['quantity'] * (int) $l['unitPrice']);
            }
        }
        $orders = $this->em->createQueryBuilder()->select('o')->from(TableOrder::class, 'o')
            ->where('o.cafe = :cafe AND o.status IN (:ok) AND o.createdAt BETWEEN :from AND :to')
            ->setParameter('cafe', $this->cafe())->setParameter('ok', [OrderStatus::Validated, OrderStatus::Served])
            ->setParameter('from', $from->modify('-1 day'))->setParameter('to', $to->modify('+2 days'))->getQuery()->getResult();
        $f = $from->format('Y-m-d');
        $t2 = $to->format('Y-m-d');
        foreach ($orders as $o) {
            $day = $this->cafe()->businessDay($o->getCreatedAt())->format('Y-m-d');
            if ($day < $f || $day > $t2) {
                continue;
            }
            foreach ($o->getLines() as $l) {
                $add($o->getTakenBy() ?? $o->getValidatedBy(), null !== $o->getClosure(), $l->getArticle()?->getName() ?? $l->getLabel(), $l->getQuantity(), $l->getQuantity() * $l->getUnitPrice());
            }
        }

        return [$open, $revenue, $byPerson];
    }

    private static function period(?string $p): string
    {
        if (!\in_array($p, TeamGoal::PERIODS, true)) {
            throw new BusinessRuleException(['Période attendue : day ou week.']);
        }

        return $p;
    }

    private static function start(string $period, \DateTimeImmutable $day): \DateTimeImmutable
    {
        return 'week' === $period ? self::monday($day) : $day->setTime(0, 0);
    }

    private static function monday(\DateTimeImmutable $day): \DateTimeImmutable
    {
        return $day->setTime(0, 0)->modify('-'.((int) $day->format('N') - 1).' days');
    }
}
