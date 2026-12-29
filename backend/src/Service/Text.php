<?php

namespace App\Service;

final class Text
{
    /** @var array<string, string> clés déjà calculées : les mêmes libellés reviennent à chaque ligne de vente */
    private static array $keys = [];

    /**
     * Clé de comparaison d'un libellé : minuscules, sans accents, espaces et ponctuation réduits.
     * « Café  grain LAVAZZA 1kg » et « cafe grain lavazza 1 kg » ne donnent pas la même clé
     * (le « 1kg » collé reste distinct), mais la casse, les accents et les espaces ne comptent plus.
     */
    public static function key(string $label): string
    {
        if (isset(self::$keys[$label])) {
            return self::$keys[$label];
        }
        if (\count(self::$keys) >= 5000) {
            self::$keys = [];
        }

        return self::$keys[$label] = self::compute($label);
    }

    private static function compute(string $label): string
    {
        $label = mb_strtolower(trim($label));
        $ascii = transliterator_transliterate('Any-Latin; Latin-ASCII', $label);
        $label = false === $ascii ? $label : $ascii;
        $label = preg_replace('/[^a-z0-9%,.\/]+/', ' ', $label) ?? $label;

        return trim(preg_replace('/\s+/', ' ', $label) ?? $label);
    }
}
