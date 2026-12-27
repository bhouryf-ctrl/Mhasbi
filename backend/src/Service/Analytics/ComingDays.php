<?php

namespace App\Service\Analytics;

use App\Entity\Article;
use App\Entity\Cafe;
use App\Entity\TeamGoal;
use App\Service\Stock\PurchasePlanner;
use Doctrine\ORM\EntityManagerInterface;

/**
 * « Prochains jours » : pour chaque jour, l'objectif de ventes, les plats à préparer et l'équipe prévue,
 * puis ce que ces ventes demandent au stock (seuil prévu) et ce qui va manquer.
 */
final class ComingDays
{
    /** Articles donnés à l'équipe avec l'objectif d'un jour */
    private const GOAL_ITEMS = 8;

    public function __construct(
        private readonly EntityManagerInterface $em,
        private readonly DemandForecast $demand,
        private readonly SalesForecast $sales,
        private readonly PurchasePlanner $planner,
        private readonly TeamReport $team,
    ) {
    }

    /** @return array<string, mixed> aujourd'hui, puis les $horizon jours suivants ; le stock pour tenir $cover jours */
    public function build(Cafe $cafe, \DateTimeImmutable $today, int $horizon, int $cover): array
    {
        $today = $today->setTime(0, 0);
        $to = $today->modify("+$horizon days");
        $days = $this->demand->days($cafe, $today, $to, $today);
        $dishes = $this->dishes($cafe, $today, $to, $today);
        $staff = $this->staff($cafe, $days, $today);
        $spend = $this->demand->spendPerGuest($cafe, $today);
        $error = $this->team->accuracy($cafe, $today)['errorPercent'];
        $sold = $this->sales->revenues($cafe, [$today->format('Y-m-d')]);

        $out = [];
        foreach ($days as $date => $d) {
            $target = $d['target'];
            [$people, $usualPeople] = $staff[$date];
            unset($d['factor']);
            $out[] = ['date' => $date] + $d + [
                // Fourchette : l'écart moyen constaté entre la prévision et les ventes des 14 derniers jours
                'low' => null === $d['expected'] || null === $error ? null : (int) round($d['expected'] * max(0, 1 - $error / 100)),
                'high' => null === $d['expected'] || null === $error ? null : (int) round($d['expected'] * (1 + $error / 100)),
                'customers' => null === $target || null === $spend || $spend <= 0 ? null : (int) round($target / $spend),
                'staff' => $people,
                'usualStaff' => $usualPeople,
                // Nettement plus de ventes que d'habitude, sans personne de plus au planning
                'needsStaff' => $people > 0 && null !== $usualPeople && $usualPeople > 0 && null !== $target && $d['usual'] > 0
                    && $target / $d['usual'] >= 1.15 * max(1, $people / $usualPeople),
                'dishes' => $dishes[$date] ?? [],
            ];
        }

        return [
            'today' => $today->format('Y-m-d'),
            'cover' => $cover,
            'soldToday' => $sold[$today->format('Y-m-d')] ?? 0,
            'errorPercent' => $error,
            'days' => $out,
            'products' => $this->planner->coverage($cafe, $cover),
        ];
    }

    /**
     * Fixer l'objectif d'un jour (null : revenir à la prévision). Les plats de l'objectif suivent : ceux de la prévision
     * pour un nouvel objectif, ceux déjà choisis par le gérant sinon, au même rythme que le nouveau montant.
     */
    public function setGoal(Cafe $cafe, \DateTimeImmutable $day, ?int $revenue, string $by, \DateTimeImmutable $today): void
    {
        $goal = $this->em->getRepository(TeamGoal::class)->findOneBy(['cafe' => $cafe, 'period' => 'day', 'startsOn' => $day]);
        if (null === $revenue) {
            if (null !== $goal) {
                $this->em->remove($goal);
                $this->em->flush();
            }

            return;
        }
        if (null === $goal) {
            $usual = $this->demand->days($cafe, $day, $day, $today)[$day->format('Y-m-d')]['target'];
            $scale = null !== $usual && $usual > 0 ? $revenue / $usual : 1;
            $dishes = $this->dishes($cafe, $day, $day, $today)[$day->format('Y-m-d')] ?? [];
            $food = array_filter($dishes, static fn ($d) => SalesTable::FOOD === $d['family']);
            $items = self::scaled(array_map(static fn ($d) => ['name' => $d['name'], 'target' => $d['quantity']], \array_slice(array_values([] === $food ? $dishes : $food), 0, self::GOAL_ITEMS)), $scale);
            $goal = new TeamGoal($cafe, 'day', $day);
            $goal->validate($items, $revenue, null, $by);
        } else {
            $old = $goal->getRevenueTarget();
            $scale = null !== $old && $old > 0 ? $revenue / $old : 1;
            $shares = $goal->getShares();
            $goal->validate(self::scaled($goal->getItems(), $scale), $revenue, $goal->getNote(), $by);
            $goal->setShares(null === $shares ? null : array_map(static fn ($s) => ['items' => self::scaled($s['items'], $scale)] + $s, $shares));
        }
        $this->em->persist($goal);
        $this->em->flush();
    }

    /**
     * @param list<array{name: string, target: int}> $items
     *
     * @return list<array{name: string, target: int}>
     */
    private static function scaled(array $items, float|int $scale): array
    {
        return array_map(static fn ($i) => ['name' => $i['name'], 'target' => max(1, (int) round($i['target'] * $scale))], $items);
    }

    /** @return array<string, list<array{name: string, family: string, quantity: int}>> articles attendus, le plus demandé d'abord (hors vente au poids) */
    private function dishes(Cafe $cafe, \DateTimeImmutable $from, \DateTimeImmutable $to, \DateTimeImmutable $today): array
    {
        $byDay = $this->demand->quantities($cafe, $from, $to, $today);
        $articles = [];
        foreach ($this->em->getRepository(Article::class)->findBy(['cafe' => $cafe]) as $a) {
            $articles[$a->getId()] = $a;
        }
        $out = [];
        foreach ($byDay as $date => $quantities) {
            $rows = [];
            foreach ($quantities as $id => $q) {
                $a = $articles[$id] ?? null;
                if (null !== $a && !$a->isSoldByWeight() && $q >= 0.5) {
                    $rows[] = ['name' => $a->getName(), 'family' => SalesTable::family($a->getCategory(), $cafe->getCategoryFamilies()), 'quantity' => (int) round($q)];
                }
            }
            usort($rows, static fn ($x, $y) => [$y['quantity'], $x['name']] <=> [$x['quantity'], $y['name']]);
            $out[$date] = $rows;
        }

        return $out;
    }

    /**
     * Personnes au planning chaque jour, et d'habitude les mêmes jours de la semaine.
     *
     * @param array<string, mixed> $days
     *
     * @return array<string, array{0: int, 1: ?int}>
     */
    private function staff(Cafe $cafe, array $days, \DateTimeImmutable $today): array
    {
        $comparable = [];
        foreach (array_keys($days) as $date) {
            $comparable[$date] = SalesForecast::comparableDays(new \DateTimeImmutable($date), $today);
        }
        $count = $this->em->getConnection()->fetchAllKeyValue(
            'SELECT date, COUNT(DISTINCT employee_id) FROM shift WHERE cafe_id = :cafe AND date IN (:dates) GROUP BY date',
            ['cafe' => $cafe->getId(), 'dates' => array_values(array_unique(array_merge(array_keys($days), ...array_values($comparable))))],
            ['dates' => \Doctrine\DBAL\ArrayParameterType::STRING],
        );
        $out = [];
        foreach ($comparable as $date => $before) {
            $known = array_values(array_intersect_key($count, array_flip($before)));
            $out[$date] = [(int) ($count[$date] ?? 0), [] === $known ? null : (int) round(array_sum($known) / \count($known))];
        }

        return $out;
    }
}
