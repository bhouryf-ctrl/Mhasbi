<?php

namespace App\Service\Analytics;

use App\Entity\Article;
use App\Entity\Cafe;
use App\Service\Accounting\AccountingReport;
use App\Service\Accounting\Period;

/**
 * Marge par plat et matrice de la carte : chaque article vendu est classé selon sa popularité
 * (part des ventes) et sa marge (prix HT moins coût de la recette).
 * - Popularité haute : au moins 70 % de la part « normale » (1 ÷ nombre d'articles).
 * - Marge haute : au moins la marge moyenne pondérée par les ventes.
 */
final class MenuMatrix
{
    public const CLASSES = [
        'star' => ['Vedette', 'Très vendu et rentable : gardez-le, mettez-le en avant.'],
        'plowhorse' => ['Gros vendeur peu rentable', 'Très vendu mais marge faible : montez un peu le prix ou baissez le coût de la recette.'],
        'puzzle' => ['Rentable mais peu vendu', 'Bonne marge mais peu de ventes : placez-le mieux sur la carte, faites-le proposer par l\'équipe.'],
        'dog' => ['Peu vendu, peu rentable', 'Ni vendu ni rentable : à revoir ou à retirer de la carte.'],
    ];

    public function __construct(private readonly AccountingReport $report)
    {
    }

    public function build(Cafe $cafe, \DateTimeImmutable $to, int $days = 90): array
    {
        $period = Period::between($to->modify(sprintf('-%d days', $days - 1)), $to);
        $sold = [];
        $revenue = [];
        $articles = [];
        foreach ($this->report->closures($cafe, $period) as $closure) {
            foreach ($closure->getLines() as $line) {
                $article = $line->getArticle();
                if (null === $article) {
                    continue;
                }
                $id = (int) $article->getId();
                $articles[$id] = $article;
                $sold[$id] = ($sold[$id] ?? 0) + $line->getQuantity();
                $revenue[$id] = ($revenue[$id] ?? 0) + ($line->getAmount() ?? $line->getQuantity() * $article->getSalePrice());
            }
        }
        $rows = [];
        $noRecipe = [];
        foreach ($articles as $id => $a) {
            if (!$a->hasRecipe() || $sold[$id] <= 0) {
                $noRecipe[] = $a->getName();
                continue;
            }
            $priceExclTax = (int) round($revenue[$id] / $sold[$id] * 100 / (100 + $a->getVatRate()));
            $cost = $this->report->recipeCost($a);
            $rows[] = [
                'articleId' => $id, 'article' => $a->getName(), 'category' => $a->getCategory(),
                'quantitySold' => $sold[$id], 'priceExclTax' => $priceExclTax, 'recipeCost' => $cost,
                'margin' => $priceExclTax - $cost, 'costRate' => $priceExclTax > 0 ? round($cost / $priceExclTax * 100, 1) : null,
                'totalMargin' => ($priceExclTax - $cost) * $sold[$id],
            ];
        }
        $count = \count($rows);
        $quantity = array_sum(array_column($rows, 'quantitySold'));
        $popularity = $count > 0 ? 0.7 / $count : 0;
        $averageMargin = $quantity > 0 ? array_sum(array_column($rows, 'totalMargin')) / $quantity : 0;
        foreach ($rows as &$r) {
            $popular = $quantity > 0 && $r['quantitySold'] / $quantity >= $popularity;
            $profitable = $r['margin'] >= $averageMargin;
            $class = $popular ? ($profitable ? 'star' : 'plowhorse') : ($profitable ? 'puzzle' : 'dog');
            $r['share'] = $quantity > 0 ? round($r['quantitySold'] / $quantity * 100, 1) : 0;
            $r['class'] = $class;
            [$r['classLabel'], $r['advice']] = self::CLASSES[$class];
        }
        unset($r);
        usort($rows, static fn ($x, $y) => $y['totalMargin'] <=> $x['totalMargin']);
        sort($noRecipe);

        return [
            'from' => $period->from->format('Y-m-d'), 'to' => $period->to->format('Y-m-d'), 'days' => $days,
            'averageMargin' => (int) round($averageMargin),
            'popularityThreshold' => round($popularity * 100, 1),
            'articles' => $rows,
            'counts' => array_map(static fn ($c) => \count(array_filter($rows, static fn ($r) => $r['class'] === $c)), array_combine(array_keys(self::CLASSES), array_keys(self::CLASSES))),
            'withoutRecipe' => $noRecipe,
            'notice' => 'Marge = prix de vente HT moins le coût de la recette au coût moyen des produits. Les articles sans recette ne sont pas classés.',
        ];
    }
}
