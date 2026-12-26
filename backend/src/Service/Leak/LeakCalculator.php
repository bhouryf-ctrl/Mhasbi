<?php

namespace App\Service\Leak;

/**
 * Calcul du contrôle anti-fuite, sans base de données (testé seul).
 *
 * Pour chaque produit, la période qui va d'un comptage au suivant donne :
 * - consommation attendue = ventes de la période × composition des articles (sorties de stock des ventes) ;
 * - consommation réelle = stock compté au début + réceptions − stock compté à la fin ;
 * - pertes déclarées (casse, périmé, voix) : justifiées, affichées à part ;
 * - écart non expliqué = réelle − attendue − pertes.
 * Toutes les quantités sont en unité de base du produit (g, ml, unité) : 1,2 kg = 1 200 g.
 *
 * Une période sans comptage de début, ou pendant laquelle un article sans composition a été vendu,
 * est marquée « Données incomplètes » au lieu de donner un écart faux.
 */
final class LeakCalculator
{
    public const NORMAL = 'normal';
    public const WATCH = 'watch';
    public const LEAK = 'leak';

    private const ORDER = ['purchase' => 0, 'sale' => 1, 'loss' => 2, 'count' => 3];

    /** Facteurs vers l'unité de base (g, ml, unité). */
    private const FACTORS = ['g' => 1, 'kg' => 1000, 'mg' => 0.001, 'ml' => 1, 'cl' => 10, 'dl' => 100, 'l' => 1000, 'u' => 1];

    /** Convertit une quantité saisie (1,2 kg, 25 cl…) dans l'unité de base du produit (g, ml, unité). */
    public static function toBase(float $quantity, string $unit): int
    {
        $u = strtolower(trim($unit));
        if (!isset(self::FACTORS[$u])) {
            throw new \InvalidArgumentException(sprintf('Unité inconnue : %s', $unit));
        }

        return (int) round($quantity * self::FACTORS[$u]);
    }

    /**
     * Quantités attendues par produit pour des ventes d'articles, d'après leur composition.
     *
     * @param array<int, int>                $sold    quantité vendue par article
     * @param array<int, array<int, int>>    $recipes composition : article → (produit → quantité par article vendu)
     *
     * @return array{byProduct: array<int, int>, uncomposed: list<int>}
     */
    public static function explode(array $sold, array $recipes): array
    {
        $byProduct = [];
        $uncomposed = [];
        foreach ($sold as $article => $quantity) {
            if ([] === ($recipes[$article] ?? [])) {
                if ($quantity > 0) {
                    $uncomposed[] = $article;
                }
                continue;
            }
            foreach ($recipes[$article] as $product => $perUnit) {
                $byProduct[$product] = ($byProduct[$product] ?? 0) + $perUnit * $quantity;
            }
        }

        return ['byProduct' => $byProduct, 'uncomposed' => $uncomposed];
    }

    /**
     * Périodes entre comptages successifs.
     *
     * Évènement : ['product' => int, 'day' => 'Y-m-d', 'slot' => int, 'kind' => purchase|sale|loss|count,
     *   'qty' => int (positif ; pour un comptage : quantité comptée, ou null si seul l'écart est connu),
     *   'adjustment' => int (comptage : compté − attendu par le stock), 'service' => ?string].
     * Le créneau (slot) range la journée : réceptions au début, services dans l'ordre, inventaire du jour à la fin.
     *
     * @param list<array<string, mixed>>               $events
     * @param array<int, int>                          $tolerances % par produit (5 par défaut)
     * @param array<int, float>                        $unitCosts  millimes par unité de base
     * @param list<array{day: string, slot: int, article: string}> $uncomposed ventes d'articles sans composition
     *
     * @return list<array<string, mixed>>
     */
    public static function intervals(array $events, array $tolerances = [], array $unitCosts = [], array $uncomposed = []): array
    {
        usort($events, static fn (array $a, array $b) => [$a['product'], $a['day'], $a['slot'], self::ORDER[$a['kind']]] <=> [$b['product'], $b['day'], $b['slot'], self::ORDER[$b['kind']]]);
        $out = [];
        $state = [];
        foreach ($events as $e) {
            $p = $e['product'];
            $s = $state[$p] ??= ['start' => null, 'sales' => 0, 'losses' => 0, 'purchases' => 0];
            if ('count' !== $e['kind']) {
                $key = ['purchase' => 'purchases', 'sale' => 'sales', 'loss' => 'losses'][$e['kind']];
                $s[$key] += (int) $e['qty'];
                $state[$p] = $s;
                continue;
            }
            $row = [
                'product' => $p,
                'day' => $e['day'],
                'slot' => $e['slot'],
                'service' => $e['service'] ?? null,
                'expected' => $s['sales'],
                'losses' => $s['losses'],
                'purchases' => $s['purchases'],
                'real' => null,
                'gap' => null,
                'gapPct' => null,
                'gapValue' => null,
                'expectedValue' => (int) round($s['sales'] * ($unitCosts[$p] ?? 0)),
                'status' => null,
                'incomplete' => null,
                // Les deux comptages de la période, pour montrer le calcul au gérant
                'startDay' => $s['start']['day'] ?? null,
                'startSlot' => $s['start']['slot'] ?? null,
                'startCounted' => $s['start']['qty'] ?? null,
                'counted' => $e['qty'] ?? null,
            ];
            if (null === $s['start']) {
                $row['incomplete'] = 'Pas de comptage au début de la période';
            } else {
                $missing = self::uncomposedBetween($uncomposed, $s['start'], $e);
                if ([] !== $missing) {
                    $row['incomplete'] = 'Articles vendus sans composition : '.implode(', ', $missing);
                } else {
                    $startCounted = $s['start']['qty'];
                    $endCounted = $e['qty'] ?? null;
                    // Les deux comptages connus : réelle = début + réceptions − fin ; sinon d'après l'écart d'ajustement
                    $real = null !== $startCounted && null !== $endCounted
                        ? $startCounted + $s['purchases'] - $endCounted
                        : $s['sales'] + $s['losses'] - (int) $e['adjustment'];
                    $gap = $real - $s['sales'] - $s['losses'];
                    $row['real'] = $real;
                    $row['gap'] = $gap;
                    $row['gapPct'] = $s['sales'] > 0 ? round(100 * $gap / $s['sales'], 1) : null;
                    // Coût de l'écart : celui de l'ajustement enregistré (lots consommés), sinon le coût unitaire du produit
                    $row['gapValue'] = (int) round($gap * ($e['unitCost'] ?? $unitCosts[$p] ?? 0));
                    $row['status'] = self::status($gap, $s['sales'], $tolerances[$p] ?? 5);
                }
            }
            $out[] = $row;
            $state[$p] = ['start' => ['day' => $e['day'], 'slot' => $e['slot'], 'qty' => $e['qty'] ?? null], 'sales' => 0, 'losses' => 0, 'purchases' => 0];
        }

        return $out;
    }

    /**
     * Ventes et pertes sans service connu (caisse unique du jour, commandes à table) : on ne peut pas les
     * répartir entre Matin et Soir. Pour ce produit et ce jour, seul le dernier comptage est gardé et ces
     * mouvements y sont rattachés : l'analyse se fait alors sur la journée entière, sans faux écart.
     *
     * @param list<array<string, mixed>> $events créneau null = service inconnu
     *
     * @return list<array<string, mixed>>
     */
    public static function consolidate(array $events, int $daySlot = 900): array
    {
        $unknown = [];
        $lastCount = [];
        $adjustments = [];
        foreach ($events as $e) {
            $key = $e['product'].'|'.$e['day'];
            if (null === $e['slot']) {
                $unknown[$key] = true;
            }
            if ('count' === $e['kind'] && null !== $e['slot']) {
                $lastCount[$key] = max($lastCount[$key] ?? -1, $e['slot']);
                $adjustments[$key] = ($adjustments[$key] ?? 0) + (int) ($e['adjustment'] ?? 0);
            }
        }
        $out = [];
        foreach ($events as $e) {
            $key = $e['product'].'|'.$e['day'];
            if (!isset($unknown[$key])) {
                $out[] = $e;
                continue;
            }
            $last = $lastCount[$key] ?? $daySlot;
            if ('count' === $e['kind']) {
                if ($e['slot'] !== $last) {
                    continue;
                }
                // Les ajustements des comptages retirés de la journée restent comptés
                $e['service'] = null;
                $e['adjustment'] = $adjustments[$key];
            }
            if (null === $e['slot']) {
                $e['slot'] = $last;
            }
            $out[] = $e;
        }

        return $out;
    }

    /** Normal dans la tolérance, à surveiller jusqu'à deux fois la tolérance, fuite probable au-delà. */
    public static function status(int $gap, int $expected, int $tolerance): string
    {
        if (0 === $gap) {
            return self::NORMAL;
        }
        if ($expected <= 0) {
            return self::LEAK;
        }
        $pct = abs(100 * $gap / $expected);

        return $pct <= $tolerance ? self::NORMAL : ($pct <= 2 * $tolerance ? self::WATCH : self::LEAK);
    }

    /** Pire de plusieurs statuts. */
    public static function worst(array $statuses): ?string
    {
        foreach ([self::LEAK, self::WATCH, self::NORMAL] as $s) {
            if (\in_array($s, $statuses, true)) {
                return $s;
            }
        }

        return null;
    }

    /**
     * Totaux d'un ensemble de périodes complètes d'un même produit.
     *
     * @param list<array<string, mixed>> $rows
     *
     * @return array{expected: int, real: int, losses: int, gap: int, gapValue: int, gapPct: ?float, status: ?string, complete: int, incomplete: int}
     */
    public static function total(array $rows, int $tolerance = 5): array
    {
        $t = ['expected' => 0, 'real' => 0, 'losses' => 0, 'gap' => 0, 'gapValue' => 0, 'complete' => 0, 'incomplete' => 0];
        foreach ($rows as $r) {
            if (null !== $r['incomplete']) {
                ++$t['incomplete'];
                continue;
            }
            ++$t['complete'];
            foreach (['expected', 'real', 'losses', 'gap', 'gapValue'] as $k) {
                $t[$k] += $r[$k];
            }
        }
        $t['gapPct'] = $t['expected'] > 0 ? round(100 * $t['gap'] / $t['expected'], 1) : null;
        $t['status'] = $t['complete'] > 0 ? self::status($t['gap'], $t['expected'], $tolerance) : null;

        return $t;
    }

    /**
     * Le calcul en clair, du premier au dernier comptage : au départ + acheté − vendu − pertes = devrait rester, puis compté.
     * Null si les périodes ne se suivent pas ou si un comptage n'est connu que par son écart.
     *
     * @param list<array<string, mixed>> $rows périodes d'un même produit, dans l'ordre
     *
     * @return array{from: string, to: string, start: int, bought: int, sold: int, losses: int, left: int, counted: int, missing: int}|null
     */
    public static function equation(array $rows): ?array
    {
        $rows = array_values(array_filter($rows, static fn (array $r) => null === $r['incomplete']));
        if ([] === $rows) {
            return null;
        }
        $previous = null;
        foreach ($rows as $r) {
            if (null === $r['startCounted'] || null === $r['counted'] || (null !== $previous && [$previous['day'], $previous['slot']] !== [$r['startDay'], $r['startSlot']])) {
                return null;
            }
            $previous = $r;
        }
        $bought = array_sum(array_column($rows, 'purchases'));
        $sold = array_sum(array_column($rows, 'expected'));
        $losses = array_sum(array_column($rows, 'losses'));
        $left = $rows[0]['startCounted'] + $bought - $sold - $losses;

        return ['from' => $rows[0]['startDay'], 'to' => $previous['day'], 'start' => $rows[0]['startCounted'], 'bought' => $bought, 'sold' => $sold,
            'losses' => $losses, 'left' => $left, 'counted' => $previous['counted'], 'missing' => $left - $previous['counted']];
    }

    /** @return list<string> articles sans composition vendus entre deux comptages (début exclu, fin incluse) */
    private static function uncomposedBetween(array $uncomposed, array $start, array $end): array
    {
        $names = [];
        foreach ($uncomposed as $u) {
            if (null === $u['slot']) {
                // Vente sans service connu : toute la journée
                $inside = $u['day'] <= $end['day'] && ($u['day'] > $start['day'] || $u['day'] === $end['day']);
            } else {
                $inside = [$u['day'], $u['slot']] > [$start['day'], $start['slot']] && [$u['day'], $u['slot']] <= [$end['day'], $end['slot']];
            }
            if ($inside) {
                $names[$u['article']] = true;
            }
        }

        return array_keys($names);
    }
}
