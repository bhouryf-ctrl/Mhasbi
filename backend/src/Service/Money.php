<?php

namespace App\Service;

/**
 * Montants en dinars tunisiens, stockés en millimes (entiers) : 1 DT = 1 000 millimes.
 */
final class Money
{
    /** 3500 → « 3,500 DT » */
    public static function format(int $millimes): string
    {
        $sign = $millimes < 0 ? '−' : '';

        return $sign.number_format(abs($millimes) / 1000, 3, ',', "\u{202F}").' DT';
    }

    /** 3500 → 3.5 */
    public static function toDinars(int $millimes): float
    {
        return $millimes / 1000;
    }
}
