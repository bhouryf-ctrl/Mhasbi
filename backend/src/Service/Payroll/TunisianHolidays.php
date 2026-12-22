<?php

namespace App\Service\Payroll;

/**
 * Jours fériés en Tunisie.
 *
 * - Fêtes à date fixe : jour de l'an, Indépendance, Martyrs, Travail, République, Femme, Évacuation, Révolution.
 * - Fêtes religieuses (calendrier hégirien) : dates prévues, qui peuvent bouger d'un jour selon l'annonce officielle
 *   (observation du croissant). À mettre à jour chaque année ; la liste exacte des jours chômés et payés
 *   pour votre activité est à confirmer avec votre comptable.
 */
final class TunisianHolidays
{
    public const FIXED = [
        '01-01' => 'Jour de l\'an',
        '03-20' => 'Fête de l\'Indépendance',
        '04-09' => 'Journée des Martyrs',
        '05-01' => 'Fête du Travail',
        '07-25' => 'Fête de la République',
        '08-13' => 'Fête de la Femme',
        '10-15' => 'Fête de l\'Évacuation',
        '12-17' => 'Fête de la Révolution',
    ];

    /** Fêtes religieuses : dates prévues par année */
    public const RELIGIOUS = [
        2025 => ['03-30' => 'Aïd el-Fitr', '03-31' => 'Aïd el-Fitr (2e jour)', '06-06' => 'Aïd el-Idha', '06-07' => 'Aïd el-Idha (2e jour)',
            '06-26' => 'Ras el Am el Hijri', '09-04' => 'Mouled'],
        2026 => ['03-21' => 'Aïd el-Fitr (2e jour)', '05-27' => 'Aïd el-Idha', '05-28' => 'Aïd el-Idha (2e jour)',
            '06-16' => 'Ras el Am el Hijri', '08-25' => 'Mouled'],
        2027 => ['03-10' => 'Aïd el-Fitr', '03-11' => 'Aïd el-Fitr (2e jour)', '05-16' => 'Aïd el-Idha', '05-17' => 'Aïd el-Idha (2e jour)',
            '06-06' => 'Ras el Am el Hijri', '08-14' => 'Mouled'],
    ];

    /** @return array<string, string> jours fériés de l'année : « AAAA-MM-JJ » => nom */
    public static function forYear(int $year): array
    {
        $days = [];
        foreach (self::FIXED as $md => $name) {
            $days[$year.'-'.$md] = $name;
        }
        foreach (self::RELIGIOUS[$year] ?? [] as $md => $name) {
            $key = $year.'-'.$md;
            $days[$key] = isset($days[$key]) ? $days[$key].' et '.$name : $name;
        }
        // En 2026, l'Aïd el-Fitr tombe le jour de l'Indépendance (20 mars)
        if (2026 === $year) {
            $days['2026-03-20'] = 'Fête de l\'Indépendance et Aïd el-Fitr';
        }
        ksort($days);

        return $days;
    }

    public static function name(\DateTimeInterface $day): ?string
    {
        return self::forYear((int) $day->format('Y'))[$day->format('Y-m-d')] ?? null;
    }

    /** @return array<string, string> jours fériés entre deux dates incluses */
    public static function between(\DateTimeInterface $from, \DateTimeInterface $to): array
    {
        $out = [];
        for ($y = (int) $from->format('Y'); $y <= (int) $to->format('Y'); ++$y) {
            foreach (self::forYear($y) as $date => $name) {
                if ($date >= $from->format('Y-m-d') && $date <= $to->format('Y-m-d')) {
                    $out[$date] = $name;
                }
            }
        }

        return $out;
    }

    /** Les dates des fêtes religieuses de cette année sont-elles connues ? */
    public static function knowsYear(int $year): bool
    {
        return isset(self::RELIGIOUS[$year]);
    }
}
