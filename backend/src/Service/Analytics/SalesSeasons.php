<?php

namespace App\Service\Analytics;

use App\Entity\Article;
use App\Entity\Cafe;
use App\Entity\SaleLine;
use App\Enum\DocumentStatus;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Ventes par type (catégorie : plats, entrées froides, vins rouges, bières…) et par saison, sur les 12 derniers mois.
 * Les chiffres de saison sont des moyennes par jour de vente, pour comparer des saisons de longueurs différentes
 * et des mois où le restaurant a fermé quelques jours.
 */
final class SalesSeasons
{
    public const SEASONS = [
        'winter' => ['Hiver', [12, 1, 2]],
        'spring' => ['Printemps', [3, 4, 5]],
        'summer' => ['Été', [6, 7, 8]],
        'autumn' => ['Automne', [9, 10, 11]],
    ];

    /** Un produit doit s'être vendu au moins autant de fois sur l'année pour être classé été / hiver. */
    private const MIN_QUANTITY = 20;

    public function __construct(private readonly EntityManagerInterface $em)
    {
    }

    /** @return array<string, mixed> */
    public function analyze(Cafe $cafe, \DateTimeImmutable $day): array
    {
        $day = $day->setTime(0, 0);
        $from = $day->modify('-364 days');
        $rows = $this->em->createQueryBuilder()
            ->select('c.businessDate AS d', 'l.label AS label', 'IDENTITY(l.article) AS article', 'SUM(l.quantity) AS qty', 'SUM(COALESCE(l.amount, 0)) AS amount')
            ->from(SaleLine::class, 'l')->join('l.closure', 'c')
            ->where('c.cafe = :cafe AND c.status != :reading AND c.businessDate BETWEEN :a AND :b')
            ->setParameter('cafe', $cafe)->setParameter('reading', DocumentStatus::Reading)
            ->setParameter('a', $from)->setParameter('b', $day)
            ->groupBy('c.businessDate', 'l.label', 'l.article')
            ->getQuery()->getArrayResult();

        $byName = $byId = $weighed = [];
        foreach ($this->em->getRepository(Article::class)->findBy(['cafe' => $cafe]) as $a) {
            $byName[$a->getName()] = $byId[$a->getId()] = $a->getCategory() ?: 'Autres';
            if ($a->isSoldByWeight()) {
                $weighed[$a->getName()] = true;
            }
        }

        // Jours de vente de chaque mois de l'année (1 à 12) et ventes de chaque produit mois par mois
        $openDays = array_fill(1, 12, []);
        $products = [];
        foreach ($rows as $r) {
            $date = $r['d'] instanceof \DateTimeInterface ? $r['d']->format('Y-m-d') : substr((string) $r['d'], 0, 10);
            $m = (int) substr($date, 5, 2);
            $openDays[$m][$date] = true;
            $name = (string) $r['label'];
            $category = (null !== $r['article'] ? ($byId[(int) $r['article']] ?? null) : null) ?? $byName[$name] ?? 'Autres';
            $p = &$products[$name];
            $p ??= ['name' => $name, 'category' => $category, 'family' => SalesTable::family($category, $cafe->getCategoryFamilies()), 'quantities' => array_fill(1, 12, 0), 'amounts' => array_fill(1, 12, 0), 'weighed' => isset($weighed[$name])];
            $p['quantities'][$m] += (int) $r['qty'];
            $p['amounts'][$m] += (int) $r['amount'];
            unset($p);
        }
        $days = array_map('count', $openDays);
        $seasonDays = array_map(static fn (array $s) => array_sum(array_map(static fn (int $m) => $days[$m], $s[1])), self::SEASONS);
        $total = array_sum(array_map(static fn (array $p) => array_sum($p['amounts']), $products));

        // Saisons : chiffre moyen par jour de vente
        $seasons = [];
        foreach (self::SEASONS as $key => [$label, $months]) {
            $revenue = 0;
            foreach ($products as $p) {
                foreach ($months as $m) {
                    $revenue += $p['amounts'][$m];
                }
            }
            $seasons[] = ['key' => $key, 'label' => $label, 'months' => $months, 'days' => $seasonDays[$key], 'revenue' => $revenue, 'perDay' => $seasonDays[$key] > 0 ? (int) round($revenue / $seasonDays[$key]) : 0];
        }

        // Produits : quantité moyenne par jour de vente dans chaque saison
        $list = [];
        foreach ($products as $p) {
            $quantity = array_sum($p['quantities']);
            $perSeason = [];
            foreach (self::SEASONS as $key => [, $months]) {
                $q = array_sum(array_map(static fn (int $m) => $p['quantities'][$m], $months));
                $perSeason[$key] = $seasonDays[$key] > 0 ? round($q / $seasonDays[$key], 2) : null;
            }
            $list[] = [
                'name' => $p['name'], 'category' => $p['category'], 'family' => $p['family'],
                'quantity' => $quantity, 'amount' => array_sum($p['amounts']), 'weighed' => $p['weighed'],
                'seasons' => $perSeason,
                'peak' => self::peak($perSeason),
                'months' => array_values(array_map(static fn (int $m) => $days[$m] > 0 ? round($p['quantities'][$m] / $days[$m], 2) : null, range(1, 12))),
            ];
        }
        usort($list, static fn ($a, $b) => $b['amount'] <=> $a['amount'] ?: strcmp($a['name'], $b['name']));

        // Types : chiffre, part, mois par mois (par jour de vente), saison forte, meilleurs produits
        $categories = [];
        foreach ($list as $p) {
            $c = &$categories[$p['category']];
            $c ??= ['name' => $p['category'], 'family' => $p['family'], 'amount' => 0, 'quantity' => 0, 'amounts' => array_fill(1, 12, 0), 'products' => []];
            $c['amount'] += $p['amount'];
            $c['quantity'] += $p['weighed'] ? 0 : $p['quantity'];
            foreach ($products[$p['name']]['amounts'] as $m => $v) {
                $c['amounts'][$m] += $v;
            }
            $c['products'][] = ['name' => $p['name'], 'quantity' => $p['quantity'], 'amount' => $p['amount'], 'peak' => $p['peak'], 'weighed' => $p['weighed']];
            unset($c);
        }
        $familyTotals = [];
        foreach ($categories as $c) {
            $familyTotals[$c['family']] = ($familyTotals[$c['family']] ?? 0) + $c['amount'];
        }
        $types = [];
        foreach ($categories as $c) {
            $perSeason = [];
            foreach (self::SEASONS as $key => [, $months]) {
                $perSeason[$key] = $seasonDays[$key] > 0 ? (int) round(array_sum(array_map(static fn (int $m) => $c['amounts'][$m], $months)) / $seasonDays[$key]) : null;
            }
            $types[] = [
                'name' => $c['name'], 'family' => $c['family'], 'amount' => $c['amount'], 'quantity' => $c['quantity'],
                'share' => $total > 0 ? round($c['amount'] / $total * 100, 1) : 0,
                'familyShare' => ($familyTotals[$c['family']] ?? 0) > 0 ? round($c['amount'] / $familyTotals[$c['family']] * 100, 1) : 0,
                'seasons' => $perSeason,
                'peak' => self::peak($perSeason),
                'months' => array_values(array_map(static fn (int $m) => $days[$m] > 0 ? (int) round($c['amounts'][$m] / $days[$m]) : null, range(1, 12))),
                'products' => \array_slice($c['products'], 0, 8),
                'count' => \count($c['products']),
            ];
        }
        usort($types, static fn ($a, $b) => $b['amount'] <=> $a['amount']);

        // Plus vendus en été qu'en hiver, et l'inverse (produits assez vendus, les deux saisons ouvertes)
        $summer = $winter = [];
        if ($seasonDays['summer'] > 0 && $seasonDays['winter'] > 0) {
            foreach ($list as $p) {
                if ($p['quantity'] < ($p['weighed'] ? 1000 : 1) * self::MIN_QUANTITY) {
                    continue;
                }
                $s = $p['seasons']['summer'];
                $w = $p['seasons']['winter'];
                $item = ['name' => $p['name'], 'category' => $p['category'], 'family' => $p['family'], 'summer' => $s, 'winter' => $w, 'quantity' => $p['quantity'], 'weighed' => $p['weighed']];
                if ($s > $w * 1.3) {
                    $summer[] = $item + ['ratio' => $w > 0 ? round($s / $w, 1) : null];
                } elseif ($w > $s * 1.3) {
                    $winter[] = $item + ['ratio' => $s > 0 ? round($w / $s, 1) : null];
                }
            }
            // Les plus gros écarts de quantité par jour d'abord : ce sont eux qui changent le stock
            $order = static fn ($a, $b) => abs($b['summer'] - $b['winter']) <=> abs($a['summer'] - $a['winter']) ?: $b['quantity'] <=> $a['quantity'];
            usort($summer, $order);
            usort($winter, $order);
        }

        return [
            'from' => $from->format('Y-m-d'),
            'to' => $day->format('Y-m-d'),
            'total' => $total,
            'seasons' => $seasons,
            'families' => array_map(static fn ($f, $v) => ['name' => $f, 'amount' => $v, 'share' => $total > 0 ? round($v / $total * 100, 1) : 0], array_keys($familyTotals), $familyTotals),
            'types' => $types,
            'summer' => \array_slice($summer, 0, 40),
            'winter' => \array_slice($winter, 0, 40),
        ];
    }

    /** @param array<string, float|int|null> $perSeason */
    private static function peak(array $perSeason): ?string
    {
        $values = array_filter($perSeason, static fn ($v) => null !== $v);
        if (\count($values) < 2 || max($values) <= 0) {
            return null;
        }
        arsort($values);
        $keys = array_keys($values);

        // Saison forte seulement si elle dépasse nettement la moyenne des autres
        $others = array_values(\array_slice($values, 1));

        return $values[$keys[0]] >= 1.15 * (array_sum($others) / \count($others)) ? $keys[0] : null;
    }
}
