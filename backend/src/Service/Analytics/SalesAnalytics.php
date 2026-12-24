<?php

namespace App\Service\Analytics;

use App\Entity\Cafe;
use App\Entity\CashClosure;
use App\Entity\SaleLine;
use App\Entity\Shift;
use App\Enum\DocumentStatus;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Analyse des ventes, produit par produit : mois après mois sur un an, tendance du mois en cours
 * (comparée aux mêmes jours du mois précédent), moyenne par jour de la semaine, et objectifs du jour
 * calculés sur les mêmes jours des semaines précédentes, partagés entre les serveurs prévus au planning.
 */
final class SalesAnalytics
{
    private const WEEKDAYS = [1 => 'lundi', 2 => 'mardi', 3 => 'mercredi', 4 => 'jeudi', 5 => 'vendredi', 6 => 'samedi', 7 => 'dimanche'];
    private const MONTHS = ['janv.', 'févr.', 'mars', 'avr.', 'mai', 'juin', 'juil.', 'août', 'sept.', 'oct.', 'nov.', 'déc.'];
    /** Nombre de semaines prises pour la moyenne d'un jour (les 4 derniers lundis, par exemple) */
    public const SAME_DAYS = 4;

    public function __construct(private readonly EntityManagerInterface $em)
    {
    }

    /** @return array<string, mixed> */
    public function analyze(Cafe $cafe, \DateTimeImmutable $day): array
    {
        $day = $day->setTime(0, 0);
        // 12 mois : le mois en cours et les 11 d'avant
        $firstMonth = $day->modify('first day of this month')->modify('-11 months');
        $rows = $this->em->createQueryBuilder()
            ->select('c.businessDate AS d', 'l.label AS label', 'IDENTITY(l.article) AS article', 'SUM(l.quantity) AS qty', 'SUM(COALESCE(l.amount, 0)) AS amount')
            ->from(SaleLine::class, 'l')->join('l.closure', 'c')
            ->where('c.cafe = :cafe AND c.status != :reading AND c.businessDate BETWEEN :a AND :b')
            ->setParameter('cafe', $cafe)->setParameter('reading', DocumentStatus::Reading)
            ->setParameter('a', $firstMonth)->setParameter('b', $day)
            ->groupBy('c.businessDate', 'l.label', 'l.article')
            ->getQuery()->getArrayResult();
        $categories = [];
        $byId = [];
        // Articles vendus au poids : leurs quantités sont des grammes, gardées à part des pièces
        $weighed = [];
        foreach ($this->em->getRepository(\App\Entity\Article::class)->findBy(['cafe' => $cafe]) as $a) {
            $categories[$a->getName()] = $byId[$a->getId()] = $a->getCategory() ?? 'Autres';
            if ($a->isSoldByWeight()) {
                $weighed[$a->getName()] = true;
            }
        }
        foreach ($rows as $r) {
            if (null !== $r['article'] && isset($byId[(int) $r['article']])) {
                $categories[(string) $r['label']] ??= $byId[(int) $r['article']];
            }
        }

        $months = [];
        for ($m = $firstMonth; $m <= $day; $m = $m->modify('+1 month')) {
            $months[] = $m->format('Y-m');
        }
        $monthIndex = array_flip($months);
        $current = $day->format('Y-m');
        $dayOfMonth = (int) $day->format('j');
        $previous = $day->modify('first day of last month');
        $previousSameDays = $previous->modify('+'.(min($dayOfMonth, (int) $previous->format('t')) - 1).' days');

        $articles = [];
        $byDate = [];
        $monthTotals = array_fill(0, \count($months), ['revenue' => 0, 'quantity' => 0]);
        foreach ($rows as $r) {
            $date = $r['d'] instanceof \DateTimeInterface ? \DateTimeImmutable::createFromInterface($r['d']) : new \DateTimeImmutable((string) $r['d']);
            $key = $date->format('Y-m-d');
            $name = (string) $r['label'];
            $qty = (int) $r['qty'];
            $amount = (int) $r['amount'];
            $i = $monthIndex[$date->format('Y-m')] ?? null;
            if (null === $i) {
                continue;
            }
            $a = &$articles[$name];
            $a ??= ['name' => $name, 'category' => $categories[$name] ?? 'Autres', 'quantities' => array_fill(0, \count($months), 0), 'amounts' => array_fill(0, \count($months), 0), 'mtd' => 0, 'previousMtd' => 0, 'mtdAmount' => 0];
            $a['quantities'][$i] += $qty;
            $a['amounts'][$i] += $amount;
            if ($date->format('Y-m') === $current) {
                $a['mtd'] += $qty;
                $a['mtdAmount'] += $amount;
            } elseif ($date >= $previous && $date <= $previousSameDays) {
                $a['previousMtd'] += $qty;
            }
            unset($a);
            $monthTotals[$i]['revenue'] += $amount;
            if (!isset($weighed[$name])) {
                $monthTotals[$i]['quantity'] += $qty;
                $byDate[$key][$name] = ($byDate[$key][$name] ?? 0) + $qty;
            }
            $byDate[$key]['__revenue'] = ($byDate[$key]['__revenue'] ?? 0) + $amount;
        }

        // Le jour de vente en cours n'est pas fini : il ne compte pas dans les moyennes par jour
        $running = $day->format('Y-m-d') === $cafe->businessDay()->format('Y-m-d') && isset($byDate[$day->format('Y-m-d')]);
        $openDays = max(1, \count($byDate) - ($running ? 1 : 0));
        $todayRevenue = $running ? ($byDate[$day->format('Y-m-d')]['__revenue'] ?? 0) : 0;
        $todayQty = [];
        foreach ($running ? $rows : [] as $r) {
            $d = $r['d'] instanceof \DateTimeInterface ? $r['d']->format('Y-m-d') : substr((string) $r['d'], 0, 10);
            if ($d === $day->format('Y-m-d')) {
                $todayQty[(string) $r['label']] = ($todayQty[(string) $r['label']] ?? 0) + (int) $r['qty'];
            }
        }
        $yearRevenue = array_sum(array_column($monthTotals, 'revenue'));
        // Mois : chiffre d'affaires TTC et projection du mois en cours au rythme des jours finis (le jour en cours compte dans ce qui reste)
        $daysInMonth = (int) $day->format('t');
        $monthList = [];
        foreach ($months as $i => $m) {
            $date = new \DateTimeImmutable($m.'-01');
            $partial = $m === $current;
            $monthList[] = [
                'month' => $m,
                'label' => self::MONTHS[(int) $date->format('n') - 1].' '.$date->format('y'),
                'revenue' => $monthTotals[$i]['revenue'],
                'quantity' => $monthTotals[$i]['quantity'],
                'partial' => $partial,
                'projection' => !$partial || $dayOfMonth <= 0 ? null : ($running && $dayOfMonth > 1
                    ? (int) round(($monthTotals[$i]['revenue'] - $todayRevenue) / ($dayOfMonth - 1) * $daysInMonth)
                    : (int) round($monthTotals[$i]['revenue'] / $dayOfMonth * $daysInMonth)),
            ];
        }
        $last = \count($months) - 1;
        $mtdRevenue = $monthTotals[$last]['revenue'];
        $previousMtdRevenue = 0;
        foreach ($byDate as $date => $values) {
            if ($date >= $previous->format('Y-m-d') && $date <= $previousSameDays->format('Y-m-d')) {
                $previousMtdRevenue += $values['__revenue'] ?? 0;
            }
        }

        // Produits : part du chiffre sur 12 mois, tendance du mois, moyenne par jour ouvert
        $list = [];
        foreach ($articles as $a) {
            $trend = $a['previousMtd'] > 0 ? round(($a['mtd'] - $a['previousMtd']) / $a['previousMtd'] * 100, 1) : null;
            $list[] = [
                'name' => $a['name'],
                'category' => $a['category'],
                'quantities' => $a['quantities'],
                'amounts' => $a['amounts'],
                'yearQuantity' => array_sum($a['quantities']),
                'yearAmount' => $sum = array_sum($a['amounts']),
                'share' => $yearRevenue > 0 ? round($sum / $yearRevenue * 100, 1) : 0,
                'monthToDate' => $a['mtd'],
                'previousMonthToDate' => $a['previousMtd'],
                'trend' => $trend,
                'status' => null === $trend ? 'new' : ($trend >= 5 ? 'up' : ($trend <= -5 ? 'down' : 'flat')),
                'perDay' => round((array_sum($a['quantities']) - ($todayQty[$a['name']] ?? 0)) / $openDays, 1),
                // Vendu au poids : quantités en grammes (affichées en kg)
                'weighed' => isset($weighed[$a['name']]),
            ];
        }
        usort($list, static fn ($x, $y) => $y['yearAmount'] <=> $x['yearAmount']);

        // Catégories, mois par mois
        $cats = [];
        foreach ($list as $a) {
            $c = &$cats[$a['category']];
            $c ??= ['name' => $a['category'], 'amounts' => array_fill(0, \count($months), 0)];
            foreach ($a['amounts'] as $i => $v) {
                $c['amounts'][$i] += $v;
            }
            unset($c);
        }
        $cats = array_values($cats);
        usort($cats, static fn ($x, $y) => array_sum($y['amounts']) <=> array_sum($x['amounts']));

        // Jours de la semaine : moyenne des 8 dernières semaines
        $weekdays = [];
        for ($w = 1; $w <= 7; ++$w) {
            $values = [];
            $offset = ((int) $day->format('N') - $w + 7) % 7 ?: 7;
            for ($k = 0; $k < 8; ++$k) {
                $d = $day->modify(sprintf('-%d days', $offset + 7 * $k));
                if (isset($byDate[$d->format('Y-m-d')])) {
                    $values[] = $byDate[$d->format('Y-m-d')]['__revenue'];
                }
            }
            $weekdays[] = ['day' => $w, 'label' => self::WEEKDAYS[$w], 'average' => [] === $values ? 0 : (int) round(array_sum($values) / \count($values)), 'weeks' => \count($values)];
        }

        return [
            'date' => $day->format('Y-m-d'),
            'months' => $monthList,
            'summary' => [
                'monthToDate' => $mtdRevenue,
                'previousMonthToDate' => $previousMtdRevenue,
                'trend' => $previousMtdRevenue > 0 ? round(($mtdRevenue - $previousMtdRevenue) / $previousMtdRevenue * 100, 1) : null,
                'projection' => $monthList[$last]['projection'],
                'previousMonth' => $monthList[$last - 1]['revenue'] ?? 0,
                'yearRevenue' => $yearRevenue,
                'averageDay' => (int) round(($yearRevenue - $todayRevenue) / $openDays),
                'openDays' => $openDays,
                'dayOfMonth' => $dayOfMonth,
            ],
            'articles' => $list,
            'categories' => $cats,
            'weekdays' => $weekdays,
            // Chiffre de chacun des 35 derniers jours (carte des jours forts)
            'days' => array_map(static fn (int $k) => ['date' => $day->modify("-$k days")->format('Y-m-d'), 'revenue' => $byDate[$day->modify("-$k days")->format('Y-m-d')]['__revenue'] ?? 0], range(34, 0)),
            'goals' => $this->goals($cafe, $day, $byDate, $categories),
        ];
    }

    /**
     * Objectifs d'une journée : pour chaque produit, la moyenne vendue les mêmes jours des 4 semaines précédentes
     * (les 4 derniers lundis pour un lundi), arrondie au plus proche ; partagée entre les serveurs prévus ce jour-là.
     * Un produit vendu moins d'une semaine sur deux ce jour-là n'a pas d'objectif (il gonflerait le total).
     *
     * @param array<string, array<string, int>> $byDate
     * @param array<string, string>             $categories
     *
     * @return array<string, mixed>
     */
    private function goals(Cafe $cafe, \DateTimeImmutable $day, array $byDate, array $categories): array
    {
        $dates = [];
        for ($k = 1; $k <= self::SAME_DAYS; ++$k) {
            $dates[] = $day->modify(sprintf('-%d days', 7 * $k))->format('Y-m-d');
        }
        $found = array_values(array_filter($dates, static fn ($d) => isset($byDate[$d])));
        $today = $byDate[$day->format('Y-m-d')] ?? [];
        $sums = [];
        $weeksSold = [];
        foreach ($found as $d) {
            foreach ($byDate[$d] as $name => $qty) {
                if ('__revenue' !== $name) {
                    $sums[$name] = ($sums[$name] ?? 0) + $qty;
                    $weeksSold[$name] = ($weeksSold[$name] ?? 0) + ($qty > 0 ? 1 : 0);
                }
            }
        }
        $lastSameDay = $byDate[$dates[0]] ?? [];

        $shifts = $this->em->getRepository(Shift::class)->findBy(['cafe' => $cafe, 'date' => $day]);
        $servers = [];
        foreach ($shifts as $s) {
            if (null !== $s->getPost() && 1 === preg_match('/serv|salle/i', $s->getPost())) {
                $servers[$s->getEmployee()->getId()] = $s->getEmployee()->getName();
            }
        }
        $count = max(1, \count($servers));

        $items = [];
        foreach ($sums as $name => $sum) {
            $target = (int) round($sum / max(1, \count($found)));
            if ($target <= 0 || 2 * ($weeksSold[$name] ?? 0) < \count($found)) {
                continue;
            }
            $sold = (int) ($today[$name] ?? 0);
            $items[] = [
                'name' => $name,
                'category' => $categories[$name] ?? 'Autres',
                'target' => $target,
                'lastSameDay' => (int) ($lastSameDay[$name] ?? 0),
                'sold' => $sold,
                'perServer' => (int) round($target / $count),
                'progress' => min(100, (int) round($sold / $target * 100)),
            ];
        }
        usort($items, static fn ($x, $y) => $y['target'] <=> $x['target']);
        $revenues = array_map(static fn ($d) => $byDate[$d]['__revenue'], $found);
        $targetRevenue = [] === $revenues ? 0 : (int) round(array_sum($revenues) / \count($revenues));

        return [
            'weekday' => self::WEEKDAYS[(int) $day->format('N')],
            'basis' => sprintf('Moyenne des %d derniers %ss', \count($found), self::WEEKDAYS[(int) $day->format('N')]),
            'weeks' => \count($found),
            'lastSameDay' => $dates[0],
            'targetRevenue' => $targetRevenue,
            'lastSameDayRevenue' => (int) ($lastSameDay['__revenue'] ?? 0),
            'soldRevenue' => (int) ($today['__revenue'] ?? 0),
            'servers' => array_values($servers),
            'perServerRevenue' => (int) round($targetRevenue / $count),
            'items' => $items,
        ];
    }
}
