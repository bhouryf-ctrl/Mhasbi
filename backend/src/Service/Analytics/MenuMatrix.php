<?php

namespace App\Service\Analytics;

use App\Entity\Article;
use App\Entity\Cafe;
use App\Service\Accounting\AccountingReport;
use App\Service\Accounting\Period;

/**
 * Marge par plat et matrice de la carte : chaque article vendu est classé selon sa popularité
 * (part des ventes) et sa marge (prix HT moins coût de la recette), famille par famille
 * (les boissons entre elles, les plats entre eux), comme le font les restaurateurs.
 * - Popularité haute : au moins 70 % de la part « normale » de sa famille (1 ÷ nombre d'articles de la famille).
 * - Marge haute : au moins la marge moyenne de sa famille, pondérée par les ventes.
 * Les articles vendus au poids (quantités en grammes) ne sont pas classés.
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
            // Remises partenaires de la journée : retirées au prorata de chaque ligne, comme dans « Marges »
            $amounts = [];
            $lines = $closure->getLines()->getValues();
            foreach ($lines as $line) {
                $article = $line->getArticle();
                $amounts[] = $line->getAmount() ?? ($article ? $line->getQuantity() * $article->getSalePrice() : 0);
            }
            $gross = array_sum($amounts);
            $keep = $gross > 0 ? max(0, $gross - $closure->getPartnerDiscount()) / $gross : 1;
            foreach ($lines as $k => $line) {
                $article = $line->getArticle();
                if (null === $article) {
                    continue;
                }
                $id = (int) $article->getId();
                $articles[$id] = $article;
                $sold[$id] = ($sold[$id] ?? 0) + $line->getQuantity();
                $revenue[$id] = ($revenue[$id] ?? 0) + (int) round(($amounts[$k] ?? 0) * $keep);
            }
        }
        $rows = [];
        $noRecipe = [];
        foreach ($articles as $id => $a) {
            if ($a->isSoldByWeight() || $sold[$id] <= 0) {
                continue;
            }
            if (!$a->hasRecipe()) {
                $noRecipe[] = $a->getName();
                continue;
            }
            $priceExclTax = (int) round($revenue[$id] / $sold[$id] * 100 / (100 + $a->getVatRate()));
            $cost = $this->report->recipeCost($a);
            $rows[] = [
                'articleId' => $id, 'article' => $a->getName(), 'category' => $a->getCategory(), 'family' => SalesTable::family($a->getCategory(), $cafe->getCategoryFamilies()),
                'quantitySold' => $sold[$id], 'priceExclTax' => $priceExclTax, 'recipeCost' => $cost,
                'margin' => $priceExclTax - $cost, 'costRate' => $priceExclTax > 0 ? round($cost / $priceExclTax * 100, 1) : null,
                'totalMargin' => ($priceExclTax - $cost) * $sold[$id],
            ];
        }
        $quantity = array_sum(array_column($rows, 'quantitySold'));
        $averageMargin = $quantity > 0 ? array_sum(array_column($rows, 'totalMargin')) / $quantity : 0;
        $families = [];
        foreach ($rows as $r) {
            $families[$r['family']] ??= ['count' => 0, 'quantity' => 0, 'totalMargin' => 0];
            ++$families[$r['family']]['count'];
            $families[$r['family']]['quantity'] += $r['quantitySold'];
            $families[$r['family']]['totalMargin'] += $r['totalMargin'];
        }
        foreach ($rows as &$r) {
            $f = $families[$r['family']];
            $popular = $f['quantity'] > 0 && $r['quantitySold'] / $f['quantity'] >= 0.7 / $f['count'];
            $profitable = $r['margin'] >= ($f['quantity'] > 0 ? $f['totalMargin'] / $f['quantity'] : 0);
            $class = $popular ? ($profitable ? 'star' : 'plowhorse') : ($profitable ? 'puzzle' : 'dog');
            $r['share'] = $f['quantity'] > 0 ? round($r['quantitySold'] / $f['quantity'] * 100, 1) : 0;
            $r['familyAverageMargin'] = $f['quantity'] > 0 ? (int) round($f['totalMargin'] / $f['quantity']) : 0;
            $r['class'] = $class;
            [$r['classLabel'], $r['advice']] = self::CLASSES[$class];
        }
        unset($r);
        usort($rows, static fn ($x, $y) => $y['totalMargin'] <=> $x['totalMargin']);
        sort($noRecipe);

        return [
            'from' => $period->from->format('Y-m-d'), 'to' => $period->to->format('Y-m-d'), 'days' => $days,
            'averageMargin' => (int) round($averageMargin),
            'families' => array_map(static fn ($f) => ['articles' => $f['count'], 'averageMargin' => $f['quantity'] > 0 ? (int) round($f['totalMargin'] / $f['quantity']) : 0], $families),
            'articles' => $rows,
            'counts' => array_map(static fn ($c) => \count(array_filter($rows, static fn ($r) => $r['class'] === $c)), array_combine(array_keys(self::CLASSES), array_keys(self::CLASSES))),
            'withoutRecipe' => $noRecipe,
            'notice' => 'Marge = prix de vente HT moins le coût de la recette au coût moyen des produits. Chaque article est comparé aux autres de sa famille (boissons, plats, autres). Les articles sans recette et ceux vendus au poids ne sont pas classés.',
        ];
    }
}
