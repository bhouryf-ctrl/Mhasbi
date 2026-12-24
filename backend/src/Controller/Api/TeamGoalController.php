<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\SaleLine;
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
    /** Articles proposés au plus */
    private const MAX_ITEMS = 12;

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
    public function suggest(Request $request): JsonResponse
    {
        $q = Payload::fromArray($request->query->all());
        $period = self::period($q->string('period', 'day'));
        $start = self::start($period, $q->date('date') ?? $this->cafe()->businessDay());
        $ranges = [];
        for ($k = 1; $k <= self::WEEKS; ++$k) {
            $from = $start->modify(sprintf('-%d days', 7 * $k));
            $ranges[] = [$from, 'week' === $period ? $from->modify('+6 days') : $from];
        }
        $sums = [];
        $seen = [];
        $revenues = [];
        foreach ($ranges as [$from, $to]) {
            [$sold, $revenue] = $this->sold($from, $to);
            if ([] === $sold) {
                continue;
            }
            $revenues[] = $revenue;
            foreach ($sold as $name => $qty) {
                $sums[$name] = ($sums[$name] ?? 0) + $qty;
                $seen[$name] = ($seen[$name] ?? 0) + 1;
            }
        }
        $periods = \count($revenues);
        $items = [];
        foreach ($sums as $name => $sum) {
            $target = (int) round($sum / max(1, $periods));
            if ($target > 0 && 2 * $seen[$name] >= $periods) {
                $items[] = ['name' => $name, 'target' => $target];
            }
        }
        usort($items, static fn ($a, $b) => $b['target'] <=> $a['target'] ?: strcmp($a['name'], $b['name']));
        $existing = $this->em->getRepository(TeamGoal::class)->findOneBy(['cafe' => $this->cafe(), 'period' => $period, 'startsOn' => $start]);

        return $this->json([
            'period' => $period,
            'startsOn' => $start->format('Y-m-d'),
            'endsOn' => ('week' === $period ? $start->modify('+6 days') : $start)->format('Y-m-d'),
            'basis' => 0 === $periods ? null : sprintf('Moyenne %s des %d dernières semaines.', 'week' === $period ? 'par semaine' : 'des mêmes jours', $periods),
            'suggested' => ['items' => \array_slice($items, 0, self::MAX_ITEMS), 'revenueTarget' => 0 === $periods ? null : (int) round(array_sum($revenues) / $periods)],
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
        $this->em->persist($goal);
        $this->em->flush();

        return $this->json($this->view($goal, $start));
    }

    private function view(TeamGoal $goal, \DateTimeImmutable $day): array
    {
        [$sold, $revenue] = $this->sold($goal->getStartsOn(), $goal->getEndsOn());
        $user = $this->getUser();
        $money = !$user instanceof User || $this->cafe()->showsMoneyTo($user);
        // Part de chacun : serveurs au planning ce jour-là (objectif du jour seulement)
        $servers = 0;
        if ('day' === $goal->getPeriod()) {
            foreach ($this->em->getRepository(Shift::class)->findBy(['cafe' => $this->cafe(), 'date' => $goal->getStartsOn()]) as $s) {
                $servers += null !== $s->getPost() && 1 === preg_match('/serv|salle/i', $s->getPost()) ? 1 : 0;
            }
        }
        $items = array_map(static function (array $i) use ($sold, $servers) {
            $done = (int) ($sold[$i['name']] ?? 0);

            return $i + ['sold' => $done, 'left' => max(0, $i['target'] - $done), 'progress' => $i['target'] > 0 ? min(100, (int) round($done / $i['target'] * 100)) : 100,
                'perServer' => $servers > 1 ? (int) ceil($i['target'] / $servers) : null];
        }, $goal->getItems());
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
        foreach ($rows as $r) {
            $revenue += (int) $r['amount'];
            if (!(int) $r['weighed']) {
                $sold[(string) $r['name']] = (int) $r['qty'];
            }
        }

        return [$sold, $revenue];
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
