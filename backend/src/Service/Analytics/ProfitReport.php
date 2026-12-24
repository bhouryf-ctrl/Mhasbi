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
 */
final class ProfitReport
{
    public function __construct(private readonly AccountingReport $report)
    {
    }

    /** @param array<string, mixed> $statement compte de résultat du même mois (AccountingReport::incomeStatement) */
    public function build(Cafe $cafe, Period $p, array $statement): array
    {
        $products = [];
        $days = [];
        $costs = [];
        foreach ($this->report->closures($cafe, $p) as $closure) {
            $day = $closure->getBusinessDate()->format('Y-m-d');
            $days[$day] ??= ['date' => $day, 'revenueExclTax' => 0, 'cost' => 0, 'margin' => 0];
            foreach ($closure->getLines() as $line) {
                $article = $line->getArticle();
                $vat = $article?->getVatRate() ?? 19;
                $ttc = $line->getAmount() ?? ($article ? $line->getQuantity() * $article->getSalePrice() : 0);
                $ht = (int) round($ttc * 100 / (100 + $vat));
                $known = null !== $article && $article->hasRecipe();
                $unit = $known ? ($costs[$article->getId()] ??= $this->report->recipeCost($article)) : 0;
                $cost = $unit * $line->getQuantity();
                $key = null !== $article ? 'a'.$article->getId() : 'l'.$line->getLabel();
                $products[$key] ??= [
                    'name' => $article?->getName() ?? $line->getLabel(), 'category' => $article?->getCategory(),
                    'family' => SalesTable::family($article?->getCategory()), 'soldByWeight' => $article?->isSoldByWeight() ?? false,
                    'quantity' => 0, 'revenueExclTax' => 0, 'cost' => 0, 'margin' => 0, 'costKnown' => $known,
                ];
                $products[$key]['quantity'] += $line->getQuantity();
                $products[$key]['revenueExclTax'] += $ht;
                $products[$key]['cost'] += $cost;
                $products[$key]['margin'] += $ht - $cost;
                $days[$day]['revenueExclTax'] += $ht;
                $days[$day]['cost'] += $cost;
                $days[$day]['margin'] += $ht - $cost;
            }
        }
        $rate = static fn (int $margin, int $revenue) => $revenue > 0 ? round($margin / $revenue * 100, 1) : null;
        foreach ($products as &$r) {
            $r['marginRate'] = $rate($r['margin'], $r['revenueExclTax']);
            $r['marginPerSale'] = $r['quantity'] > 0 && !$r['soldByWeight'] ? intdiv($r['margin'], $r['quantity']) : null;
        }
        unset($r);
        usort($products, static fn ($a, $b) => $b['margin'] <=> $a['margin']);

        $families = [];
        foreach ([SalesTable::FOOD, SalesTable::DRINKS, SalesTable::OTHER] as $f) {
            $rows = array_filter($products, static fn ($r) => $r['family'] === $f);
            if ([] === $rows) {
                continue;
            }
            $revenue = array_sum(array_column($rows, 'revenueExclTax'));
            $margin = array_sum(array_column($rows, 'margin'));
            $families[] = ['family' => $f, 'revenueExclTax' => $revenue, 'cost' => array_sum(array_column($rows, 'cost')), 'margin' => $margin, 'marginRate' => $rate($margin, $revenue)];
        }

        $productMargin = array_sum(array_column($products, 'margin'));
        $cogs = $statement['costOfGoodsSold'];
        $losses = (int) $cogs['losses'] + (int) $cogs['inventory'];
        $charges = (int) $statement['totalOverhead'];
        $openDays = \count($days);
        $chargesPerDay = $openDays > 0 ? intdiv($charges + $losses, $openDays) : 0;
        ksort($days);
        $days = array_values(array_map(static fn ($d) => $d + ['marginRate' => $rate($d['margin'], $d['revenueExclTax']), 'afterCharges' => $d['margin'] - $chargesPerDay], $days));

        $result = $productMargin - $losses - $charges;

        return [
            'period' => $p->label(), 'from' => $p->from->format('Y-m-d'), 'to' => $p->to->format('Y-m-d'),
            'month' => [
                'revenueExclTax' => array_sum(array_column($products, 'revenueExclTax')),
                'cost' => array_sum(array_column($products, 'cost')),
                'productMargin' => $productMargin,
                'losses' => $losses,
                'charges' => $charges,
                'chargesDetail' => $statement['overhead'],
                'result' => $result,
                'openDays' => $openDays,
                'chargesPerDay' => $chargesPerDay,
                // Gain par jour qu'il faut faire pour couvrir les charges
                'breakEvenPerDay' => $chargesPerDay,
            ],
            'families' => $families,
            'days' => $days,
            'products' => array_values($products),
            'withoutRecipe' => array_values(array_map(static fn ($r) => $r['name'], array_filter($products, static fn ($r) => !$r['costKnown']))),
            'notice' => 'Marge = prix de vente HT moins le coût de la recette (coût moyen des produits). Charges du mois : factures de frais, dépenses et salaires. Pertes : casse et écarts d\'inventaire. La marge d\'un jour après charges retire une part égale des charges du mois à chaque jour de vente.',
        ];
    }
}
