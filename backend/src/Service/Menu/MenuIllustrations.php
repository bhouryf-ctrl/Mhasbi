<?php

namespace App\Service\Menu;

/**
 * Photos d'illustration des articles et des produits (public/img/menu/<clé>.webp, voir CREDITS.md), utilisées quand
 * l'établissement n'a pas mis sa propre photo. Mêmes règles que l'application (lib/core/illustrations.dart),
 * générées à partir de design/illustrations/rules.json.
 */
final class MenuIllustrations
{
    private const ARTICLES = [
        'chicha' => ['chicha', 'narguil', 'شيشة'],
        'bambalouni' => ['bambalouni', 'beignet', 'ftayer', 'donut', 'بمبالوني'],
        'croissant' => ['croissant', 'viennoiserie', 'pain au', 'brioche', 'chausson'],
        'crepe' => ['crêpe', 'crepe', 'gaufre', 'pancake'],
        'gateau' => ['gâteau', 'gateau', 'cake', 'tarte', 'pâtisserie', 'patisserie', 'dessert', 'fondant', 'tiramisu', 'cheesecake', 'baklawa', 'makroudh', 'mille-feuille'],
        'glace' => ['glace', 'sorbet', 'ice cream'],
        'the-pignons' => ['pignon', 'amande', 'بندق'],
        'the-menthe' => ['thé', 'infusion', 'tisane', 'verveine', 'menthe', 'شاي', 'تاي'],
        'chocolat' => ['chocolat', 'cacao', 'شكلاطة'],
        'cappuccino' => ['cappuccino', 'capucin', 'capussin', 'latte', 'crème', 'creme', 'direct', 'noisette', 'macchiato', 'كابوسان'],
        'expresso' => ['café', 'cafe', 'expresso', 'espresso', 'turc', 'قهوة'],
        'citronnade' => ['citronnade', 'citron', 'limonade', 'mojito', 'قازوز'],
        'smoothie' => ['smoothie', 'fraise', 'milkshake', 'frappé', 'frappe', 'fruits rouges'],
        'jus-orange' => ['jus', 'orange', 'cocktail', 'ananas', 'mangue', 'عصير'],
        'soda' => ['soda', 'canette', 'cola', 'boga', 'fanta', 'schweppes', 'sprite', 'gazeuse', 'apla'],
        'citronnade' => ['sirop'],
        'eau' => ['eau', 'water', 'safia', 'sabrine', 'ماء'],
        'pizza' => ['pizza'],
        'sandwich' => ['sandwich', 'panini', 'burger', 'chapati', 'baguette', 'mlawi', 'tacos', 'makloub', 'libanais', 'kafteji', 'fricassé', 'fricasse'],
        'salade' => ['salade', 'entrée'],
        'omelette' => ['omelette', 'oeuf', 'œuf', 'petit-déj', 'petit déj', 'ojja', 'brik', 'chakchouka'],
        'plat' => ['escalope', 'poulet', 'viande', 'grillade', 'brochette', 'steak', 'kebab', 'côtelette', 'merguez', 'plat', 'couscous', 'poisson', 'spaghetti', 'pâtes', 'pates', 'lasagne', 'riz', 'kamounia', 'lablabi'],
    ];

    private const PRODUCTS = [
        'chicha' => ['tabac', 'jirak', 'mo3assel', 'معسل', 'chicha'],
        'grains-cafe' => ['café', 'cafe', 'grain', 'moulu', 'expresso'],
        'chocolat' => ['chocolat', 'cacao'],
        'lait' => ['lait', 'crème', 'creme', 'chantilly'],
        'soda' => ['soda', 'canette', 'cola', 'boga', 'fanta', 'schweppes', 'apla'],
        'eau' => ['eau', 'safia'],
        'the-menthe' => ['thé', 'menthe', 'verveine'],
        'jus-orange' => ['orange', 'jus', 'citron'],
        'croissant' => ['croissant', 'viennoiserie'],
        'gateau' => ['gâteau', 'gateau', 'cake'],
    ];

    public static function article(string $name, ?string $category = null): string
    {
        return self::match(self::ARTICLES, $name) ?? self::match(self::ARTICLES, $category ?? '') ?? 'defaut';
    }

    public static function product(string $name): ?string
    {
        return self::match(self::PRODUCTS, $name);
    }

    public static function url(string $key): string
    {
        return '/img/menu/'.$key.'.webp';
    }

    /** @param array<string, list<string>> $rules */
    private static function match(array $rules, string $text): ?string
    {
        $t = mb_strtolower($text);
        $tokens = array_values(array_filter(preg_split("/[\\s,.'’()\\/+-]+/u", $t) ?: []));
        foreach ($rules as $key => $words) {
            foreach ($words as $w) {
                $long = str_contains($w, ' ') || mb_strlen($w) > 4;
                $hit = $long ? str_contains($t, $w) : (bool) array_filter($tokens, static fn (string $tok) => $tok === $w || (str_starts_with($tok, $w) && mb_strlen($tok) <= mb_strlen($w) + 2));
                if ($hit) {
                    return $key;
                }
            }
        }

        return null;
    }
}
