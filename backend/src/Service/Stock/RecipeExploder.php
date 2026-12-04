<?php

namespace App\Service\Stock;

use App\Entity\Product;
use App\Entity\SaleLine;

/**
 * Convertit des ventes en ingrédients consommés grâce aux fiches recettes.
 */
final class RecipeExploder
{
    /**
     * @param iterable<SaleLine> $lines
     *
     * @return list<array{product: Product, quantity: int}> une entrée par produit, quantités cumulées
     */
    public function explode(iterable $lines): array
    {
        $totals = [];
        foreach ($lines as $line) {
            $article = $line->getArticle();
            if (null === $article || $line->getQuantity() <= 0) {
                continue;
            }
            foreach ($article->getRecipe() as $ingredient) {
                $product = $ingredient->getProduct();
                $key = spl_object_id($product);
                $totals[$key] ??= ['product' => $product, 'quantity' => 0];
                $totals[$key]['quantity'] += $ingredient->getQuantity() * $line->getQuantity();
            }
        }

        return array_values($totals);
    }
}
