<?php

namespace App\Service\Hr;

/** Nombres et dates en toutes lettres, en arabe (pour les contrats de travail). */
final class ArabicWords
{
    private const UNITS = ['', 'واحد', 'اثنان', 'ثلاثة', 'أربعة', 'خمسة', 'ستة', 'سبعة', 'ثمانية', 'تسعة', 'عشرة',
        'أحد عشر', 'اثنا عشر', 'ثلاثة عشر', 'أربعة عشر', 'خمسة عشر', 'ستة عشر', 'سبعة عشر', 'ثمانية عشر', 'تسعة عشر'];
    private const TENS = ['', '', 'عشرون', 'ثلاثون', 'أربعون', 'خمسون', 'ستون', 'سبعون', 'ثمانون', 'تسعون'];
    private const HUNDREDS = ['', 'مائة', 'مائتان', 'ثلاثمائة', 'أربعمائة', 'خمسمائة', 'ستمائة', 'سبعمائة', 'ثمانمائة', 'تسعمائة'];
    /** Mois tels qu'on les écrit en Tunisie. */
    public const MONTHS = ['', 'جانفي', 'فيفري', 'مارس', 'أفريل', 'ماي', 'جوان', 'جويلية', 'أوت', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر'];

    public static function number(int $n): string
    {
        if (0 === $n) {
            return 'صفر';
        }
        if ($n >= 1_000_000) {
            return (string) $n;
        }
        $parts = [];
        $thousands = intdiv($n, 1000);
        $rest = $n % 1000;
        if ($thousands > 0) {
            $parts[] = match (true) {
                1 === $thousands => 'ألف',
                2 === $thousands => 'ألفان',
                $thousands <= 10 => self::below1000($thousands).' آلاف',
                default => self::below1000($thousands).' ألف',
            };
        }
        if ($rest > 0) {
            $parts[] = self::below1000($rest);
        }

        return implode(' و', $parts);
    }

    /** « ثلاثمائة و ثمانية و أربعون دينارا و 285 مليما » */
    public static function money(int $millimes): string
    {
        $dinars = intdiv($millimes, 1000);
        $mil = $millimes % 1000;
        $text = self::number($dinars).' '.($dinars >= 3 && $dinars <= 10 ? 'دنانير' : 'دينارا');

        return $mil > 0 ? sprintf('%s و %d مليما', $text, $mil) : $text;
    }

    /** « 01 جويلية 2016 » */
    public static function date(\DateTimeInterface $d): string
    {
        return sprintf('%s %s %s', $d->format('d'), self::MONTHS[(int) $d->format('n')], $d->format('Y'));
    }

    private static function below1000(int $n): string
    {
        $parts = [];
        if ($n >= 100) {
            $parts[] = self::HUNDREDS[intdiv($n, 100)];
            $n %= 100;
        }
        if ($n > 0) {
            $parts[] = $n < 20 ? self::UNITS[$n] : (0 === $n % 10 ? self::TENS[intdiv($n, 10)] : self::UNITS[$n % 10].' و'.self::TENS[intdiv($n, 10)]);
        }

        return implode(' و', $parts);
    }
}
