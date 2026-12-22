<?php

namespace App\Service\Hr;

/** Nombres et dates en toutes lettres, en français (pour les contrats de travail). */
final class FrenchWords
{
    private const UNITS = ['zéro', 'un', 'deux', 'trois', 'quatre', 'cinq', 'six', 'sept', 'huit', 'neuf', 'dix',
        'onze', 'douze', 'treize', 'quatorze', 'quinze', 'seize', 'dix-sept', 'dix-huit', 'dix-neuf'];
    private const TENS = ['', '', 'vingt', 'trente', 'quarante', 'cinquante', 'soixante', 'soixante', 'quatre-vingt', 'quatre-vingt'];
    public const MONTHS = ['', 'janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre'];

    /** Le nom est-il écrit en lettres arabes ? (sinon le contrat est en français) */
    public static function isArabic(?string $text): bool
    {
        return null !== $text && 1 === preg_match('/\p{Arabic}/u', $text);
    }

    public static function number(int $n): string
    {
        if ($n < 0 || $n >= 1_000_000) {
            return (string) $n;
        }
        if ($n < 1000) {
            return self::below1000($n);
        }
        $thousands = intdiv($n, 1000);
        $rest = $n % 1000;
        $text = 1 === $thousands ? 'mille' : self::below1000($thousands, false).' mille';

        return $rest > 0 ? $text.' '.self::below1000($rest) : $text;
    }

    /** « trois cent quarante-huit dinars et 285 millimes » */
    public static function money(int $millimes): string
    {
        $dinars = intdiv($millimes, 1000);
        $mil = $millimes % 1000;
        $text = self::number($dinars).' '.($dinars > 1 ? 'dinars' : 'dinar');

        return $mil > 0 ? sprintf('%s et %d millimes', $text, $mil) : $text;
    }

    /** « 1er juillet 2016 » */
    public static function date(\DateTimeInterface $d): string
    {
        $day = (int) $d->format('j');

        return sprintf('%s %s %s', 1 === $day ? '1er' : $day, self::MONTHS[(int) $d->format('n')], $d->format('Y'));
    }

    /** $plural : « cents », « quatre-vingts » en fin de nombre (pas devant « mille ») */
    private static function below1000(int $n, bool $plural = true): string
    {
        $parts = [];
        $hundreds = intdiv($n, 100);
        $rest = $n % 100;
        if ($hundreds > 0) {
            $parts[] = 1 === $hundreds ? 'cent' : self::UNITS[$hundreds].' cent'.($plural && 0 === $rest ? 's' : '');
        }
        if ($rest > 0 || 0 === $n) {
            $parts[] = self::below100($rest, $plural);
        }

        return implode(' ', $parts);
    }

    private static function below100(int $n, bool $plural): string
    {
        if ($n < 20) {
            return self::UNITS[$n];
        }
        $ten = intdiv($n, 10);
        $unit = $n % 10;
        if (7 === $ten || 9 === $ten) {
            $unit += 10;
        }
        $base = self::TENS[$ten];
        if (0 === $unit) {
            return 8 === $ten && $plural ? 'quatre-vingts' : $base;
        }
        $joiner = 1 === $unit && 8 !== $ten ? ' et ' : '-';
        if (11 === $unit && 7 === $ten) {
            $joiner = ' et ';
        }

        return $base.$joiner.self::UNITS[$unit];
    }
}
