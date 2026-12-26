<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\Product;
use App\Entity\RecipeLine;
use App\Enum\DocumentStatus;
use App\Exception\BusinessRuleException;
use App\Service\Leak\LeakAnalyzer;
use App\Service\Leak\LeakCalculator;
use App\Service\Money;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\Routing\Attribute\Route;

/**
 * Contrôle anti-fuite : écart entre ce que les ventes auraient dû consommer et ce qui est vraiment
 * sorti du stock, plus l'argent qui manque en caisse. Réservé au gérant et au propriétaire.
 */
#[Route('/api/leaks')]
final class LeakController extends ApiController
{
    public const TEAM_NOTE = 'Un écart n\'est pas une preuve : vérifiez d\'abord les compositions, les comptages et les pertes non déclarées.';

    /**
     * Vue d'ensemble : ?period=service|day|week|month (mois par défaut) &date=Y-m-d &service=Matin…
     */
    #[Route('', methods: ['GET'])]
    public function overview(Request $request, LeakAnalyzer $analyzer): JsonResponse
    {
        $period = \in_array($request->query->get('period'), ['service', 'day', 'week', 'month'], true) ? (string) $request->query->get('period') : 'month';
        $date = self::day($request->query->get('date'));
        $service = self::text($request->query->get('service'));
        [$from, $to, $prevFrom, $prevTo] = self::range($period, $date);
        $heatFrom = min($from, $to->modify('-6 days'));
        $all = $analyzer->analyze($this->cafe(), min($prevFrom, $heatFrom), $to);
        if ('service' === $period && null === $service) {
            $service = $all['services'][\count($all['services']) - 1] ?? null;
        }

        $current = self::slice($all, $from, $to, $service);
        $previous = self::slice($all, $prevFrom, $prevTo, $service);
        $totals = self::totals($current);
        $before = self::totals($previous);
        $reliability = self::reliability($current, $from, $to);

        return $this->json([
            'period' => $period,
            'from' => $from->format('Y-m-d'),
            'to' => $to->format('Y-m-d'),
            'service' => $service,
            'services' => $all['services'],
            'hero' => [
                'total' => $totals['total'],
                'stock' => $totals['stock'],
                'money' => $totals['money'],
                'previous' => $before['total'],
                'change' => $before['total'] > 0 ? round(100 * ($totals['total'] - $before['total']) / $before['total'], 1) : null,
                // Sans aucun comptage complet, la fuite de stock n'est pas mesurée : ne pas afficher « 0 DT »
                'stockMeasured' => $reliability['complete'] > 0,
            ],
            'top' => array_slice(array_values(array_filter($totals['products'], static fn ($p) => $p['complete'] > 0 && $p['gap'] > 0)), 0, 5),
            'products' => $totals['products'],
            'heatmap' => self::heatmap(self::slice($all, $heatFrom, $to, null), $heatFrom, $to, $all['services']),
            'insights' => self::insights($current, $totals, $before, $period),
            'reliability' => $reliability,
        ]);
    }

    /** Détail d'un produit sur ?days=30 jours : courbe attendu / réel, périodes, articles qui le consomment. */
    #[Route('/products/{id}', methods: ['GET'], requirements: ['id' => '\d+'])]
    public function product(int $id, Request $request, LeakAnalyzer $analyzer): JsonResponse
    {
        $product = $this->own(Product::class, $id);
        $days = max(7, min(92, (int) $request->query->get('days', 30)));
        $to = self::day($request->query->get('date'));
        $from = $to->modify('-'.($days - 1).' days');
        $all = $analyzer->analyze($this->cafe(), $from, $to);
        $rows = array_values(array_filter($all['rows'], static fn ($r) => $r['product'] === $id));

        $series = [];
        foreach ($rows as $r) {
            if (null !== $r['incomplete']) {
                continue;
            }
            $series[$r['day']] ??= ['day' => $r['day'], 'expected' => 0, 'real' => 0, 'losses' => 0];
            $series[$r['day']]['expected'] += $r['expected'];
            $series[$r['day']]['real'] += $r['real'];
            $series[$r['day']]['losses'] += $r['losses'];
        }

        // Articles vendus qui utilisent ce produit, avec leur part de la consommation attendue
        $perUnit = [];
        foreach ($this->em->getRepository(RecipeLine::class)->findBy(['product' => $product]) as $line) {
            $perUnit[$line->getArticle()->getId()] = [$line->getArticle()->getName(), $line->getQuantity()];
        }
        $articles = [];
        if ([] !== $perUnit) {
            $sold = $this->em->createQuery(
                'SELECT IDENTITY(l.article) AS article, SUM(l.quantity) AS quantity FROM App\Entity\SaleLine l JOIN l.closure c
                 WHERE c.cafe = :cafe AND c.status = :validated AND c.businessDate BETWEEN :from AND :to AND l.article IN (:articles) GROUP BY l.article'
            )->setParameter('cafe', $this->cafe())->setParameter('validated', DocumentStatus::Validated)
                ->setParameter('from', $from, 'date_immutable')->setParameter('to', $to, 'date_immutable')
                ->setParameter('articles', array_keys($perUnit))->getArrayResult();
            foreach ($sold as $s) {
                [$name, $qty] = $perUnit[(int) $s['article']];
                $articles[] = ['articleId' => (int) $s['article'], 'article' => $name, 'sold' => (int) $s['quantity'], 'perUnit' => $qty, 'consumed' => (int) $s['quantity'] * $qty];
            }
            $sum = array_sum(array_column($articles, 'consumed'));
            foreach ($articles as &$a) {
                $a['share'] = $sum > 0 ? round(100 * $a['consumed'] / $sum, 1) : 0.0;
            }
            unset($a);
            usort($articles, static fn ($a, $b) => $b['consumed'] <=> $a['consumed']);
        }

        return $this->json([
            'productId' => $id,
            'product' => $product->getName(),
            'unit' => $product->getUnit()->value,
            'tolerance' => $product->getLeakTolerance(),
            'from' => $from->format('Y-m-d'),
            'to' => $to->format('Y-m-d'),
            'totals' => LeakCalculator::total($rows, $product->getLeakTolerance()),
            'equation' => LeakCalculator::equation($rows),
            'series' => array_values($series),
            'periods' => array_map(self::row(...), array_reverse($rows)),
            'articles' => $articles,
            'recipes' => \count($perUnit),
        ]);
    }

    /** Tolérance d'écart du produit, en % de la consommation attendue : { tolerance: 1…50 } */
    #[Route('/products/{id}/tolerance', methods: ['PUT'], requirements: ['id' => '\d+'])]
    public function tolerance(int $id, Request $request): JsonResponse
    {
        $product = $this->own(Product::class, $id);
        $tolerance = Payload::fromRequest($request)->int('tolerance');
        if (null === $tolerance || $tolerance < 1 || $tolerance > 50) {
            throw new BusinessRuleException(['La tolérance doit être comprise entre 1 % et 50 %.']);
        }
        $product->setLeakTolerance($tolerance);
        $this->em->flush();

        return $this->json(['productId' => $id, 'tolerance' => $product->getLeakTolerance()]);
    }

    /** Un service en détail, façon ticket : ?date=Y-m-d&service=Matin (sans service : la journée). */
    #[Route('/service', methods: ['GET'])]
    public function service(Request $request, LeakAnalyzer $analyzer): JsonResponse
    {
        $date = self::day($request->query->get('date'));
        $service = self::text($request->query->get('service'));
        $all = $analyzer->analyze($this->cafe(), $date, $date);
        $match = static fn (?string $s) => mb_strtolower((string) $s) === mb_strtolower((string) $service);
        $rows = array_values(array_filter($all['rows'], static fn ($r) => $match($r['service'])));
        $money = array_values(array_filter($all['money'], static fn ($m) => $match($m['service'])));
        $stock = array_sum(array_map(static fn ($r) => max(0, (int) $r['gapValue']), $rows));
        $missing = array_sum(array_column($money, 'missing'));

        return $this->json([
            'date' => $date->format('Y-m-d'),
            'service' => $service,
            'team' => $analyzer->team($this->cafe(), $date, $service),
            'products' => array_map(self::row(...), $rows),
            'money' => $money,
            'stock' => $stock,
            'cash' => $missing,
            'total' => $stock + $missing,
            'status' => LeakCalculator::worst(array_filter(array_column($rows, 'status'))),
        ]);
    }

    /**
     * Écarts selon la composition de l'équipe, sur ?weeks=4 semaines (formule Premium).
     * Formulation neutre : on décrit les services, on n'accuse personne.
     */
    #[Route('/team', methods: ['GET'])]
    public function team(Request $request, LeakAnalyzer $analyzer): JsonResponse
    {
        $weeks = max(1, min(12, (int) $request->query->get('weeks', 4)));
        $to = self::day($request->query->get('date'));
        $from = $to->modify('-'.(7 * $weeks - 1).' days');
        $all = $analyzer->analyze($this->cafe(), $from, $to);

        $cells = [];
        foreach ($all['rows'] as $r) {
            if (null === $r['service'] || null !== $r['incomplete']) {
                continue;
            }
            $key = $r['day'].'|'.$r['service'];
            $cells[$key] ??= ['day' => $r['day'], 'service' => $r['service'], 'value' => 0, 'statuses' => []];
            $cells[$key]['value'] += max(0, (int) $r['gapValue']);
            $cells[$key]['statuses'][] = $r['status'];
        }
        foreach ($all['money'] as $m) {
            if (null === $m['service']) {
                continue;
            }
            $key = $m['day'].'|'.$m['service'];
            $cells[$key] ??= ['day' => $m['day'], 'service' => $m['service'], 'value' => 0, 'statuses' => []];
            $cells[$key]['value'] += $m['missing'];
        }

        $groups = [];
        foreach ($cells as $cell) {
            $team = $analyzer->team($this->cafe(), new \DateTimeImmutable($cell['day']), $cell['service']);
            if ([] === $team) {
                continue;
            }
            $names = array_column($team, 'name');
            $key = implode('|', $names);
            $groups[$key] ??= ['team' => $names, 'services' => 0, 'total' => 0, 'leaks' => 0];
            ++$groups[$key]['services'];
            $groups[$key]['total'] += $cell['value'];
            if (LeakCalculator::LEAK === LeakCalculator::worst($cell['statuses'])) {
                ++$groups[$key]['leaks'];
            }
        }
        $overall = [] === $cells ? 0 : (int) round(array_sum(array_column($cells, 'value')) / \count($cells));
        foreach ($groups as &$g) {
            $g['average'] = (int) round($g['total'] / $g['services']);
            $g['sentence'] = sprintf(
                'Pendant les %d service%s où travaillaient %s, l\'écart moyen est de %s par service.',
                $g['services'],
                $g['services'] > 1 ? 's' : '',
                self::names($g['team']),
                Money::format($g['average']),
            );
        }
        unset($g);
        $groups = array_values($groups);
        usort($groups, static fn ($a, $b) => [$b['average'], $b['services']] <=> [$a['average'], $a['services']]);

        return $this->json([
            'from' => $from->format('Y-m-d'),
            'to' => $to->format('Y-m-d'),
            'weeks' => $weeks,
            'average' => $overall,
            'groups' => $groups,
            'note' => self::TEAM_NOTE,
        ]);
    }

    /** @return array{0: \DateTimeImmutable, 1: \DateTimeImmutable, 2: \DateTimeImmutable, 3: \DateTimeImmutable} */
    private static function range(string $period, \DateTimeImmutable $date): array
    {
        return match ($period) {
            'service', 'day' => [$date, $date, $date->modify('-1 day'), $date->modify('-1 day')],
            'week' => [$date->modify('-6 days'), $date, $date->modify('-13 days'), $date->modify('-7 days')],
            // Du 1er du mois à la date ; comparé au même nombre de jours du mois précédent
            default => (function () use ($date): array {
                $from = $date->modify('first day of this month');
                $prevFrom = $from->modify('-1 month');
                $prevTo = min($prevFrom->modify('+'.((int) $date->format('j') - 1).' days'), $from->modify('-1 day'));

                return [$from, $date, $prevFrom, $prevTo];
            })(),
        };
    }

    /** Lignes et caisses d'une sous-période, éventuellement d'un seul service. */
    private static function slice(array $all, \DateTimeImmutable $from, \DateTimeImmutable $to, ?string $service): array
    {
        $f = $from->format('Y-m-d');
        $t = $to->format('Y-m-d');
        $keep = static fn (string $day, ?string $s) => $day >= $f && $day <= $t && (null === $service || mb_strtolower((string) $s) === mb_strtolower($service));
        $sold = [];
        foreach ($all['sold'] as $pid => $days) {
            foreach ($days as $day => $qty) {
                if ($day >= $f && $day <= $t) {
                    $sold[$pid] = ($sold[$pid] ?? 0) + $qty;
                }
            }
        }

        return [
            'rows' => array_values(array_filter($all['rows'], static fn ($r) => $keep($r['day'], $r['service']))),
            'money' => array_values(array_filter($all['money'], static fn ($m) => $keep($m['day'], $m['service']))),
            'products' => $all['products'],
            'sold' => $sold,
            'service' => $service,
        ];
    }

    private static function totals(array $slice): array
    {
        $products = LeakAnalyzer::byProduct($slice['rows']);
        $stock = array_sum(array_map(static fn ($p) => max(0, $p['gapValue']), $products));
        $money = array_sum(array_column($slice['money'], 'missing'));

        return ['products' => $products, 'stock' => $stock, 'money' => $money, 'total' => $stock + $money];
    }

    private static function heatmap(array $slice, \DateTimeImmutable $from, \DateTimeImmutable $to, array $services): array
    {
        $days = [];
        for ($d = $from; $d <= $to; $d = $d->modify('+1 day')) {
            $days[] = $d->format('Y-m-d');
        }
        $cells = [];
        $put = static function (string $day, ?string $service, int $value, ?string $status) use (&$cells): void {
            $key = $day.'|'.($service ?? '');
            $cells[$key] ??= ['day' => $day, 'service' => $service, 'value' => 0, 'statuses' => [], 'stock' => [], 'cash' => [], 'incomplete' => 0, 'measured' => 0];
            $cells[$key]['value'] += $value;
            if (null !== $status) {
                $cells[$key]['statuses'][] = $status;
            }
        };
        foreach ($slice['rows'] as $r) {
            if (null !== $r['incomplete']) {
                $put($r['day'], $r['service'], 0, null);
                ++$cells[$r['day'].'|'.($r['service'] ?? '')]['incomplete'];
                continue;
            }
            $put($r['day'], $r['service'], max(0, (int) $r['gapValue']), $r['status']);
            $key = $r['day'].'|'.($r['service'] ?? '');
            ++$cells[$key]['measured'];
            $cells[$key]['stock'][] = $r['status'];
        }
        foreach ($slice['money'] as $m) {
            $status = $m['missing'] > 0 ? LeakCalculator::WATCH : LeakCalculator::NORMAL;
            $put($m['day'], $m['service'], $m['missing'], $status);
            $cells[$m['day'].'|'.($m['service'] ?? '')]['cash'][] = $status;
        }

        return [
            'days' => $days,
            'services' => $services,
            'cells' => array_values(array_map(static function (array $c): array {
                // Stock et caisse séparés : une caisse juste ne rend pas « normale » une journée sans comptage de stock
                $c['stockStatus'] = 0 === $c['measured'] ? null : LeakCalculator::worst($c['stock']);
                $c['cashStatus'] = LeakCalculator::worst($c['cash']);
                $c['status'] = 0 === $c['measured'] && LeakCalculator::NORMAL === LeakCalculator::worst($c['statuses']) ? 'unmeasured' : LeakCalculator::worst($c['statuses']);
                unset($c['statuses'], $c['stock'], $c['cash']);

                return $c;
            }, $cells)),
        ];
    }

    /** Phrases courtes, à lire d'un coup d'œil. */
    private static function insights(array $slice, array $totals, array $before, string $period): array
    {
        $out = [];
        $label = ['service' => 'ce service', 'day' => 'aujourd\'hui', 'week' => 'cette semaine', 'month' => 'ce mois'][$period];
        $previous = ['service' => 'le service précédent', 'day' => 'hier', 'week' => 'la semaine précédente', 'month' => 'le mois dernier'][$period];
        $top = $totals['products'][0] ?? null;
        if (null !== $top && $top['gapValue'] > 0 && $totals['stock'] > 0) {
            $out[] = sprintf('« %s » explique %d %% de la fuite de stock %s (%s).', $top['product'], (int) round(100 * $top['gapValue'] / $totals['stock']), $label, Money::format($top['gapValue']));
        }
        $byService = [];
        foreach ($slice['rows'] as $r) {
            if (null !== $r['service'] && null === $r['incomplete']) {
                $byService[$r['service']] = ($byService[$r['service']] ?? 0) + max(0, (int) $r['gapValue']);
            }
        }
        arsort($byService);
        $sum = array_sum($byService);
        if (null === $slice['service'] && \count($byService) > 1 && $sum > 0) {
            $worst = array_key_first($byService);
            $out[] = sprintf('Le service du %s concentre %d %% des écarts de stock.', mb_strtolower($worst), (int) round(100 * $byService[$worst] / $sum));
        }
        $short = array_filter($slice['money'], static fn ($m) => $m['missing'] > 0);
        if ([] !== $short) {
            $out[] = sprintf('Il manque %s en caisse sur %d clôture%s.', Money::format($totals['money']), \count($short), \count($short) > 1 ? 's' : '');
        }
        if ($before['total'] > 0 && $totals['total'] !== $before['total']) {
            $change = (int) round(100 * ($totals['total'] - $before['total']) / $before['total']);
            if (0 !== $change) {
                $out[] = sprintf('La fuite %s de %d %% par rapport à %s.', $change < 0 ? 'baisse' : 'augmente', abs($change), $previous);
            }
        }
        $complete = array_filter($slice['rows'], static fn ($r) => null === $r['incomplete']);
        if ([] !== $complete && 0 === $totals['total']) {
            $out[] = 'Aucune fuite sur la période : les écarts restent dans les tolérances.';
        }
        if ([] === $slice['rows']) {
            $out[] = 'Pas encore de comptage sur la période : faites une passation ou un inventaire pour lancer le contrôle.';
        }

        return array_slice($out, 0, 4);
    }

    /** Part des périodes calculées et raisons précises de ce qui manque. */
    private static function reliability(array $slice, \DateTimeImmutable $from, \DateTimeImmutable $to): array
    {
        $rows = $slice['rows'];
        $complete = \count(array_filter($rows, static fn ($r) => null === $r['incomplete']));
        $reasons = [];
        foreach ($rows as $r) {
            if (null !== $r['incomplete']) {
                $key = $r['productName'].'|'.$r['incomplete'];
                $reasons[$key] ??= ['productId' => $r['product'], 'product' => $r['productName'], 'reason' => $r['incomplete'], 'count' => 0];
                ++$reasons[$key]['count'];
            }
        }
        // Produits vendus mais jamais comptés sur la période : leur écart est inconnu
        $counted = array_flip(array_column($rows, 'product'));
        $uncounted = 0;
        foreach ($slice['sold'] as $pid => $qty) {
            if ($qty > 0 && !isset($counted[$pid]) && isset($slice['products'][$pid])) {
                ++$uncounted;
                if ($uncounted <= 5) {
                    $reasons['u'.$pid] = ['productId' => $pid, 'product' => $slice['products'][$pid]->getName(), 'reason' => 'Vendu mais pas compté sur la période', 'count' => 1];
                }
            }
        }
        $total = \count($rows) + $uncounted;
        $score = $total > 0 ? (int) round(100 * $complete / $total) : 0;
        usort($reasons, static fn ($a, $b) => $b['count'] <=> $a['count']);

        return [
            'score' => $score,
            'complete' => $complete,
            'incomplete' => $total - $complete,
            'level' => $total === 0 ? 'none' : ($score >= 90 ? 'good' : ($score >= 60 ? 'partial' : 'low')),
            'message' => match (true) {
                0 === $total => 'Aucun comptage sur la période : le contrôle démarre à la première passation ou au premier inventaire.',
                $score >= 90 => 'Données fiables : presque toutes les périodes ont un comptage au début et à la fin.',
                default => sprintf('Données incomplètes : %d période%s sur %d ne peuvent pas être calculées.', $total - $complete, $total - $complete > 1 ? 's' : '', $total),
            },
            'reasons' => array_slice(array_values($reasons), 0, 8),
        ];
    }

    private static function row(array $r): array
    {
        return [
            'productId' => $r['product'],
            'product' => $r['productName'],
            'unit' => $r['unit'],
            'day' => $r['day'],
            'service' => $r['service'],
            'expected' => $r['expected'],
            'real' => $r['real'],
            'losses' => $r['losses'],
            'purchases' => $r['purchases'],
            'gap' => $r['gap'],
            'gapPct' => $r['gapPct'],
            'gapValue' => $r['gapValue'],
            'status' => $r['status'],
            'incomplete' => $r['incomplete'],
            'tolerance' => $r['tolerance'],
        ];
    }

    private static function names(array $names): string
    {
        if (\count($names) <= 1) {
            return $names[0] ?? '';
        }

        return implode(', ', \array_slice($names, 0, -1)).' et '.end($names);
    }

    private static function day(mixed $value): \DateTimeImmutable
    {
        $d = \is_string($value) ? \DateTimeImmutable::createFromFormat('!Y-m-d', $value) : false;

        return false !== $d && Payload::plausible($d) ? $d : new \DateTimeImmutable('today');
    }

    private static function text(mixed $value): ?string
    {
        return \is_string($value) && '' !== trim($value) ? mb_substr(trim($value), 0, 30) : null;
    }
}
