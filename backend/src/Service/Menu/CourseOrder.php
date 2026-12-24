<?php

namespace App\Service\Menu;

use App\Service\Text;

/**
 * Ordre d'un repas pour la carte en ligne : entrées, plats, desserts, puis boissons et le reste.
 * Les catégories d'un même rang gardent l'ordre de la carte.
 */
final class CourseOrder
{
    /** Mots-clés (sans accents, en minuscules) par rang */
    private const COURSES = [
        ['entree', 'salade', 'soupe', 'chorba', 'brik', 'starter', 'mezze', 'tapas', 'amuse'],
        ['plat', 'pizza', 'pate', 'pasta', 'grillade', 'viande', 'poisson', 'couscous', 'ojja', 'sandwich', 'burger', 'tajine', 'specialite', 'menu'],
        ['dessert', 'patisserie', 'gateau', 'glace', 'crepe', 'gaufre', 'sucre'],
        ['boisson', 'cafe', 'the', 'jus', 'soda', 'eau', 'cocktail', 'smoothie', 'chicha'],
    ];

    public static function rank(string $category): int
    {
        $key = Text::key($category);
        foreach (self::COURSES as $rank => $words) {
            foreach ($words as $w) {
                if (1 === preg_match('/\b'.$w.'s?\b/', $key)) {
                    return $rank;
                }
            }
        }

        return \count(self::COURSES);
    }

    /**
     * @template T
     *
     * @param array<string, T> $categories catégorie => articles, dans l'ordre de la carte
     *
     * @return array<string, T>
     */
    public static function sort(array $categories): array
    {
        $position = array_flip(array_map('strval', array_keys($categories)));
        uksort($categories, static fn ($a, $b) => [self::rank((string) $a), $position[(string) $a]] <=> [self::rank((string) $b), $position[(string) $b]]);

        return $categories;
    }
}
