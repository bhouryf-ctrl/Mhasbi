<?php

namespace App\Service\Onboarding;

use App\Enum\BusinessType;
use App\Enum\Unit;

/**
 * Catalogue de départ proposé à l'inscription, selon l'activité.
 * Le gérant l'ajuste ensuite à ses produits, ses dosages et ses prix ;
 * les boutiques et « autres activités » partent d'un catalogue vide.
 */
final class StarterCatalog
{
    /**
     * @return array{
     *     products: array<string, array{0: Unit, 1: ?int}>,
     *     articles: array<string, array{0: string, 1: array<string, int>}>
     * } produits : nom => [unité, contenance] ; articles : nom => [catégorie, [produit => quantité par vente]]
     */
    public static function for(BusinessType $type): array
    {
        return match ($type) {
            BusinessType::Cafe => [
                'products' => [
                    'Café en grain' => [Unit::Gram, null],
                    'Lait' => [Unit::Milliliter, null],
                    'Chocolat en poudre' => [Unit::Gram, null],
                    'Sachet de thé' => [Unit::Piece, null],
                    'Sirop' => [Unit::Milliliter, 700],
                    'Canette de soda' => [Unit::Piece, null],
                ],
                'articles' => [
                    'Expresso' => ['Boissons chaudes', ['Café en grain' => 14]],
                    'Noisette' => ['Boissons chaudes', ['Café en grain' => 14, 'Lait' => 20]],
                    'Cappuccino' => ['Boissons chaudes', ['Café en grain' => 14, 'Lait' => 120]],
                    'Café latte' => ['Boissons chaudes', ['Café en grain' => 14, 'Lait' => 200]],
                    'Chocolat chaud' => ['Boissons chaudes', ['Chocolat en poudre' => 25, 'Lait' => 200]],
                    'Thé' => ['Boissons chaudes', ['Sachet de thé' => 1]],
                    'Sirop' => ['Boissons fraîches', ['Sirop' => 20]],
                    'Canette de soda' => ['Boissons fraîches', ['Canette de soda' => 1]],
                ],
            ],
            BusinessType::Restaurant => [
                'products' => [
                    'Pâtes' => [Unit::Gram, null],
                    'Riz' => [Unit::Gram, null],
                    'Blanc de poulet' => [Unit::Gram, null],
                    'Viande hachée' => [Unit::Gram, null],
                    'Tomates' => [Unit::Gram, null],
                    'Huile d\'olive' => [Unit::Milliliter, 1000],
                    'Pain' => [Unit::Piece, null],
                    'Eau minérale 0,5 L' => [Unit::Piece, null],
                    'Canette de soda' => [Unit::Piece, null],
                ],
                'articles' => [
                    'Spaghetti bolognaise' => ['Plats', ['Pâtes' => 150, 'Viande hachée' => 100, 'Tomates' => 80, 'Huile d\'olive' => 10]],
                    'Escalope de poulet' => ['Plats', ['Blanc de poulet' => 200, 'Riz' => 120, 'Huile d\'olive' => 15]],
                    'Salade tunisienne' => ['Entrées', ['Tomates' => 150, 'Huile d\'olive' => 15]],
                    'Sandwich poulet' => ['Sandwichs', ['Pain' => 1, 'Blanc de poulet' => 100, 'Tomates' => 40]],
                    'Eau minérale' => ['Boissons', ['Eau minérale 0,5 L' => 1]],
                    'Canette de soda' => ['Boissons', ['Canette de soda' => 1]],
                ],
            ],
            BusinessType::TeaRoom => [
                'products' => [
                    'Café en grain' => [Unit::Gram, null],
                    'Lait' => [Unit::Milliliter, null],
                    'Thé vert' => [Unit::Gram, null],
                    'Menthe' => [Unit::Gram, null],
                    'Pignons' => [Unit::Gram, null],
                    'Farine' => [Unit::Gram, null],
                    'Beurre' => [Unit::Gram, null],
                    'Sucre' => [Unit::Gram, null],
                    'Œufs' => [Unit::Piece, null],
                    'Chocolat' => [Unit::Gram, null],
                    'Baklawa' => [Unit::Gram, null],
                ],
                'articles' => [
                    'Expresso' => ['Boissons chaudes', ['Café en grain' => 14]],
                    'Cappuccino' => ['Boissons chaudes', ['Café en grain' => 14, 'Lait' => 120]],
                    'Thé à la menthe' => ['Thés', ['Thé vert' => 3, 'Menthe' => 5, 'Sucre' => 15]],
                    'Thé aux pignons' => ['Thés', ['Thé vert' => 3, 'Pignons' => 10, 'Sucre' => 15]],
                    'Millefeuille' => ['Pâtisseries', ['Farine' => 40, 'Beurre' => 30, 'Sucre' => 25, 'Lait' => 60, 'Œufs' => 1]],
                    'Gâteau au chocolat (part)' => ['Pâtisseries', ['Farine' => 30, 'Beurre' => 25, 'Sucre' => 30, 'Œufs' => 1, 'Chocolat' => 30]],
                    'Croissant' => ['Viennoiseries', ['Farine' => 50, 'Beurre' => 25, 'Sucre' => 6]],
                    // Vendue au poids : le prix est au kilo, la recette est pour 1 g vendu
                    'Baklawa (au kilo)' => ['Pâtisseries tunisiennes', ['Baklawa' => 1], true],
                ],
            ],
            BusinessType::Bakery => [
                'products' => [
                    'Farine' => [Unit::Gram, null],
                    'Levure' => [Unit::Gram, null],
                    'Beurre' => [Unit::Gram, null],
                    'Sucre' => [Unit::Gram, null],
                    'Œufs' => [Unit::Piece, null],
                    'Lait' => [Unit::Milliliter, null],
                    'Chocolat' => [Unit::Gram, null],
                ],
                'articles' => [
                    'Baguette' => ['Pains', ['Farine' => 250, 'Levure' => 5]],
                    'Croissant' => ['Viennoiseries', ['Farine' => 50, 'Beurre' => 25, 'Sucre' => 6, 'Levure' => 2, 'Lait' => 15]],
                    'Pain au chocolat' => ['Viennoiseries', ['Farine' => 50, 'Beurre' => 25, 'Sucre' => 6, 'Levure' => 2, 'Chocolat' => 10]],
                    'Gâteau au chocolat (part)' => ['Pâtisseries', ['Farine' => 30, 'Beurre' => 25, 'Sucre' => 30, 'Œufs' => 1, 'Chocolat' => 30]],
                ],
            ],
            // Revente en l'état : chaque article vendu sort une unité du produit de même nom
            BusinessType::Grocery => self::resale([
                'Eau minérale 1,5 L' => 'Boissons',
                'Canette de soda' => 'Boissons',
                'Lait 1 L' => 'Crèmerie',
                'Huile 1 L' => 'Épicerie',
                'Pâtes 500 g' => 'Épicerie',
                'Sucre 1 kg' => 'Épicerie',
                'Café moulu 250 g' => 'Épicerie',
            ]),
            BusinessType::Shop, BusinessType::Other => ['products' => [], 'articles' => []],
        };
    }

    /** @param array<string, string> $items article => catégorie */
    private static function resale(array $items): array
    {
        $catalog = ['products' => [], 'articles' => []];
        foreach ($items as $name => $category) {
            $catalog['products'][$name] = [Unit::Piece, null];
            $catalog['articles'][$name] = [$category, [$name => 1]];
        }

        return $catalog;
    }
}
