<?php

namespace App\Service\Analytics;

use App\Entity\Cafe;
use App\Service\Accounting\AccountingReport;
use App\Service\Accounting\Period;

/**
 * Gain du mois : ce que rapporte chaque produit (prix de vente HT moins le coût de sa recette),
 * chaque jour et chaque famille (cuisine, boissons, autres), puis ce qui reste après les charges du mois.
 *
 * Gain d'un jour après charges : gain des produits du jour moins une part des charges du mois,
 * répartie à parts égales sur les jours où l'on a vendu.
 *
 * Marge exacte d'un produit : sa marge moins sa part des salaires, des autres charges et des pertes.
 * Un produit qui fait 10 % des ventes porte 10 % des charges ; mois en cours : les charges des seuls jours déjà vendus.
 */
final class ProfitReport
{
    public function __construct(private readonly AccountingReport $report)
    {
    }

    /** @param array<string, mixed> $statement compte de résultat du même mois (AccountingReport::incomeStatement) */
    public function build(Cafe $cafe, Period $p, array $statement, ?\DateTimeImmutable $today = null): array
    {
        $today = ($today ?? new \DateTimeImmutable('today'))->setTime(0, 0);
        $products = [];
        $days = [];
        $costs = [];
        foreach ($this->report->closures($cafe, $p) as $closure) {
            $day = $closure->getBusinessDate()->format('Y-m-d');
            $days[$day] ??= ['date' => $day, 'revenueExclTax' => 0, 'cost' => 0, 'margin' => 0, 'estimated' => 0];
            $lines = [];
            foreach ($closure->getLines() as $line) {
                $article = $line->getArticle();
                $lines[] = [$line, $article, $line->getAmount() ?? ($article ? $line->getQuantity() * $article->getSalePrice() : 0)];
            }
            // Remises partenaires de la journée : retirées des ventes au prorata de chaque ligne
            $gross = array_sum(array_column($lines, 2));
            $keep = $gross > 0 ? max(0, $gross - $closure->getPartnerDiscount()) / $gross : 1;
            foreach ($lines as [$line, $article, $ttc]) {
                $vat = $line->getVatRate(); // comme la déclaration de TVA
                $ht = (int) round($ttc * $keep * 100 / (100 + $vat));
                $known = null !== $article && $article->hasRecipe();
                $cost = $known ? ($costs[$article->getId()] ??= $this->report->recipeCost($article)) * $line->getQuantity() : 0;
                $key = null !== $article ? 'a'.$article->getId() : 'l'.$line->getLabel();
                $products[$key] ??= [
                    'name' => $article?->getName() ?? $line->getLabel(), 'category' => $article?->getCategory(),
                    'family' => SalesTable::family($article?->getCategory(), $cafe->getCategoryFamilies()), 'soldByWeight' => $article?->isSoldByWeight() ?? false,
                    'quantity' => 0, 'revenueInclTax' => 0, 'revenueExclTax' => 0, 'cost' => 0, 'margin' => 0, 'costKnown' => $known,
                    'days' => [],
                ];
                $products[$key]['quantity'] += $line->getQuantity();
                $products[$key]['revenueInclTax'] += (int) round($ttc * $keep);
                $products[$key]['revenueExclTax'] += $ht;
                $products[$key]['cost'] += $cost;
                $products[$key]['days'][$day] = ($products[$key]['days'][$day] ?? 0) + $ht;
            }
        }
        $rate = static fn (int $margin, int $revenue) => $revenue > 0 ? round($margin / $revenue * 100, 1) : null;

        // Taux de marge connu par famille (produits avec recette), puis tous produits confondus
        $known = array_filter($products, static fn ($r) => $r['costKnown']);
        $knownRate = static function (array $rows): ?float {
            $revenue = array_sum(array_column($rows, 'revenueExclTax'));

            return $revenue > 0 ? ($revenue - array_sum(array_column($rows, 'cost'))) / $revenue : null;
        };
        $overallRate = $knownRate($known);
        $familyRates = [];
        foreach ([SalesTable::FOOD, SalesTable::DRINKS, SalesTable::OTHER] as $f) {
            $familyRates[$f] = $knownRate(array_filter($known, static fn ($r) => $r['family'] === $f)) ?? $overallRate;
        }

        // Sans recette, le coût est inconnu : marge estimée au taux des produits de la même famille (jamais 100 %)
        foreach ($products as &$r) {
            $r['estimated'] = !$r['costKnown'];
            if ($r['estimated']) {
                $estimate = $familyRates[$r['family']];
                $r['cost'] = null === $estimate ? null : (int) round($r['revenueExclTax'] * (1 - $estimate));
            }
            $r['margin'] = null === $r['cost'] ? null : $r['revenueExclTax'] - $r['cost'];
            foreach ($r['days'] as $day => $ht) {
                $cost = null === $r['cost'] || 0 === $r['revenueExclTax'] ? 0 : (int) round($r['cost'] * $ht / $r['revenueExclTax']);
                $days[$day]['revenueExclTax'] += $ht;
                $days[$day]['cost'] += $cost;
                $days[$day]['margin'] += null === $r['cost'] ? 0 : $ht - $cost;
                if ($r['estimated']) {
                    $days[$day]['estimated'] += $ht;
                }
            }
            unset($r['days']);
            $r['marginRate'] = null === $r['margin'] ? null : $rate($r['margin'], $r['revenueExclTax']);
            $r['marginPerSale'] = null !== $r['margin'] && $r['quantity'] > 0 && !$r['soldByWeight'] ? intdiv($r['margin'], $r['quantity']) : null;
        }
        unset($r);
        usort($products, static fn ($a, $b) => ($b['margin'] ?? PHP_INT_MIN) <=> ($a['margin'] ?? PHP_INT_MIN));

        $families = [];
        foreach ([SalesTable::FOOD, SalesTable::DRINKS, SalesTable::OTHER] as $f) {
            $rows = array_filter($products, static fn ($r) => $r['family'] === $f);
            if ([] === $rows) {
                continue;
            }
            $revenue = array_sum(array_column($rows, 'revenueExclTax'));
            $margin = array_sum(array_map(static fn ($r) => $r['margin'] ?? 0, $rows));
            $estimated = array_sum(array_map(static fn ($r) => $r['estimated'] ? $r['revenueExclTax'] : 0, $rows));
            $families[] = ['family' => $f, 'revenueExclTax' => $revenue, 'cost' => array_sum(array_map(static fn ($r) => $r['cost'] ?? 0, $rows)), 'margin' => $margin,
                'marginRate' => $rate($margin, $revenue), 'estimatedShare' => $revenue > 0 ? round($estimated / $revenue * 100, 1) : 0];
        }

        $revenue = array_sum(array_column($products, 'revenueExclTax'));
        $productMargin = array_sum(array_map(static fn ($r) => $r['margin'] ?? 0, $products));
        $estimatedRevenue = array_sum(array_map(static fn ($r) => $r['estimated'] ? $r['revenueExclTax'] : 0, $products));
        $cogs = $statement['costOfGoodsSold'];
        $losses = (int) $cogs['losses'] + (int) $cogs['inventory'];
        $charges = (int) $statement['totalOverhead'];
        $openDays = \count($days);

        // Jours de vente attendus sur le mois : tous ceux du mois passé ; pour le mois en cours, le rythme déjà vu prolongé
        $current = $today >= $p->from && $today <= $p->to;
        $daysInMonth = (int) $p->to->format('j');
        $elapsed = $current ? (int) $today->format('j') : $daysInMonth;
        $expectedDays = $openDays > 0 ? max($openDays, (int) round($openDays / $elapsed * $daysInMonth)) : 0;
        $chargesPerDay = $expectedDays > 0 ? intdiv($charges + $losses, $expectedDays) : 0;
        $marginRate = $revenue > 0 ? $productMargin / $revenue : null;

        // Marge exacte : chaque produit porte les salaires et les charges à hauteur de sa part dans les ventes
        $wages = array_sum(array_map(static fn ($o) => 'Salaires' === $o['category'] ? (int) $o['amount'] : 0, $statement['overhead']));
        $elapsedShare = $expectedDays > 0 ? $openDays / $expectedDays : 0;
        $wageRate = $revenue > 0 ? $wages * $elapsedShare / $revenue : 0;
        $otherRate = $revenue > 0 ? ($charges - $wages + $losses) * $elapsedShare / $revenue : 0;
        foreach ($products as &$r) {
            $r['wages'] = (int) round($r['revenueExclTax'] * $wageRate);
            $r['otherCharges'] = (int) round($r['revenueExclTax'] * $otherRate);
            $r['netMargin'] = null === $r['margin'] || $revenue <= 0 ? null : $r['margin'] - $r['wages'] - $r['otherCharges'];
            $r['netRate'] = null === $r['netMargin'] ? null : $rate($r['netMargin'], $r['revenueExclTax']);
            $r['netPerSale'] = null !== $r['netMargin'] && $r['quantity'] > 0 && !$r['soldByWeight'] ? (int) round($r['netMargin'] / $r['quantity']) : null;
        }
        unset($r);
        usort($products, static fn ($a, $b) => ($b['netMargin'] ?? PHP_INT_MIN) <=> ($a['netMargin'] ?? PHP_INT_MIN));

        ksort($days);
        $days = array_values(array_map(static fn ($d) => [
            'date' => $d['date'], 'revenueExclTax' => $d['revenueExclTax'], 'cost' => $d['cost'], 'margin' => $d['margin'],
            'marginRate' => $rate($d['margin'], $d['revenueExclTax']), 'afterCharges' => $d['margin'] - $chargesPerDay,
            'estimatedShare' => $d['revenueExclTax'] > 0 ? round($d['estimated'] / $d['revenueExclTax'] * 100, 1) : 0,
        ], $days));

        $result = $productMargin - $losses - $charges;
        // Aucune recette saisie : pas de taux à copier, la marge serait 0 et la perte fausse. On ne montre ni marge ni résultat.
        $noRecipe = $revenue > 0 && [] === $known;
        $top = $products;
        usort($top, static fn ($x, $y) => $y['revenueExclTax'] <=> $x['revenueExclTax']);
        $warnings = [];
        // Une épicerie ou une boutique n'a pas de recette : le coût vient de l'article suivi en stock
        $recipes = 'recipe' === \App\Service\Trade\Lexicon::for($cafe->getBusinessType())['costFrom'];
        if ($noRecipe) {
            $warnings[] = $recipes
                ? 'Ajoutez les recettes de vos 5 produits les plus vendus pour voir votre marge : sans aucune recette, le coût des produits n\'est pas connu.'
                : 'Activez le suivi du stock de vos 5 produits les plus vendus pour voir votre marge : sans lui, leur coût n\'est pas connu.';
            $estimatedRevenue = 0;
        }
        if ($estimatedRevenue > 0 && !$noRecipe) {
            $warnings[] = sprintf($recipes
                ? '%s %% de vos ventes n\'ont pas de recette : leur marge est estimée d\'après les autres produits de la même famille. Ajoutez leur recette pour un chiffre sûr.'
                : '%s %% de vos ventes viennent d\'articles sans suivi du stock : leur marge est estimée d\'après les autres produits. Activez leur suivi pour un chiffre sûr.',
                str_replace('.', ',', (string) round($estimatedRevenue / max(1, $revenue) * 100, 1)));
        }
        if ($current) {
            $warnings[] = 'Mois en cours : certaines charges (loyer, factures) ne sont peut-être pas encore saisies.';
        }

        return [
            'period' => $p->label(), 'from' => $p->from->format('Y-m-d'), 'to' => $p->to->format('Y-m-d'), 'current' => $current,
            'noRecipe' => $noRecipe,
            'topWithoutRecipe' => $noRecipe ? array_slice(array_map(static fn ($r) => $r['name'], $top), 0, 5) : [],
            'month' => [
                'revenueExclTax' => $revenue,
                'cost' => array_sum(array_map(static fn ($r) => $r['cost'] ?? 0, $products)),
                'productMargin' => $noRecipe ? null : $productMargin,
                'marginRate' => null === $marginRate || $noRecipe ? null : round($marginRate * 100, 1),
                'estimatedShare' => $revenue > 0 ? round($estimatedRevenue / $revenue * 100, 1) : 0,
                'losses' => $losses,
                'charges' => $charges,
                'chargesDetail' => $statement['overhead'],
                'wages' => $wages,
                // Part des ventes HT prise par les salaires, et par les autres charges et les pertes
                'wageRate' => round($wageRate * 100, 1),
                'otherRate' => round($otherRate * 100, 1),
                'result' => $noRecipe ? null : $result,
                'openDays' => $openDays,
                'expectedOpenDays' => $expectedDays,
                'chargesPerDay' => $chargesPerDay,
                // Marge à faire par jour de vente pour couvrir les charges, et les ventes HT que cela demande
                'breakEvenPerDay' => $chargesPerDay,
                'breakEvenSalesPerDay' => null !== $marginRate && $marginRate > 0 ? (int) round($chargesPerDay / $marginRate) : null,
                'salesPerDay' => $openDays > 0 ? intdiv($revenue, $openDays) : 0,
                // Mois en cours : la marge moyenne par jour prolongée jusqu'à la fin du mois, moins les charges et les pertes
                'projectedResult' => $current && $openDays > 0 && !$noRecipe ? (int) round($productMargin / $openDays * $expectedDays) - $losses - $charges : null,
            ],
            'families' => $families,
            'days' => $days,
            'products' => array_values($products),
            'withoutRecipe' => array_values(array_map(static fn ($r) => $r['name'], array_filter($products, static fn ($r) => $r['estimated']))),
            'warnings' => $warnings,
            'notice' => 'Marge = prix de vente HT (remises partenaires retirées) moins leur coût, au coût moyen actuel des produits. Charges du mois : factures de frais, dépenses et salaires. Pertes : casse et écarts d\'inventaire. La marge d\'un jour après charges retire à chaque jour de vente une part égale des charges, répartie sur les jours de vente attendus du mois. Marge exacte d\'un produit : sa marge moins sa part des salaires, des charges et des pertes, selon sa part dans les ventes.',
        ];
    }
}
