<?php

namespace App\Service\Room;

use App\Entity\DiningTable;
use App\Exception\BusinessRuleException;

/**
 * Murs d'un plan : le contour intérieur de la salle, angle par angle ([x, y] en cases), à angles droits,
 * dans le sens des aiguilles d'une montre. Même règle dans l'application (mobile/lib/core/room_walls.dart).
 */
final class RoomWalls
{
    public const MAX_CORNERS = 40;
    /** Un mur plus court n'est qu'un tremblement du trait */
    private const SHORTEST = 0.4;

    /**
     * Murs envoyés par l'application, vérifiés.
     *
     * @param list<array{float, float}> $walls
     *
     * @return list<array{float, float}>
     */
    public static function check(array $walls): array
    {
        $out = [];
        foreach ($walls as [$x, $y]) {
            if (min($x, $y) < -1 || max($x, $y) > DiningTable::PLAN_SIZE + 1) {
                throw new BusinessRuleException(['Les murs dépassent du plan : retracez-les.']);
            }
            $out[] = [round($x, 2), round($y, 2)];
        }
        if (\count($out) > self::MAX_CORNERS) {
            throw new BusinessRuleException([sprintf('%d angles de mur au plus.', self::MAX_CORNERS)]);
        }
        if (!self::closed($out)) {
            throw new BusinessRuleException(['Les murs de la salle se croisent ou ne se ferment pas : retracez-les.']);
        }

        return self::clockwise($out);
    }

    /**
     * Contour relevé sur une image, remis à angles droits. Null : rien d'utilisable.
     *
     * @param list<array{float, float}> $points
     *
     * @return list<array{float, float}>|null
     */
    public static function square(array $points): ?array
    {
        // Chaque côté va plutôt en travers ou plutôt en long ; les côtés de même sens qui se suivent n'en font qu'un
        $runs = [];
        $n = \count($points);
        for ($i = 0; $i < $n; ++$i) {
            [$a, $b] = [$points[$i], $points[($i + 1) % $n]];
            [$dx, $dy] = [abs($b[0] - $a[0]), abs($b[1] - $a[1])];
            if (max($dx, $dy) < 1e-6) {
                continue;
            }
            $across = $dx >= $dy;
            $runs[] = ['across' => $across, 'at' => $across ? ($a[1] + $b[1]) / 2 : ($a[0] + $b[0]) / 2, 'long' => max($dx, $dy)];
        }
        $runs = self::joined($runs);
        while (($n = \count($runs)) >= 4) {
            $short = null;
            $least = self::SHORTEST;
            foreach ($runs as $i => $run) {
                $long = abs($runs[($i + 1) % $n]['at'] - $runs[($i - 1 + $n) % $n]['at']);
                if ($long < $least) {
                    [$short, $least] = [$i, $long];
                }
            }
            if (null === $short) {
                break;
            }
            array_splice($runs, $short, 1);
            $runs = self::joined($runs);
        }
        $n = \count($runs);
        if ($n < 4 || $n % 2 || $n > self::MAX_CORNERS) {
            return null;
        }
        $corners = [];
        foreach ($runs as $i => $run) {
            $next = $runs[($i + 1) % $n];
            $corners[] = array_map(static fn (float $v) => round($v, 1), $run['across'] ? [$next['at'], $run['at']] : [$run['at'], $next['at']]);
        }

        return self::closed($corners) ? self::clockwise($corners) : null;
    }

    /** @param list<array{across: bool, at: float, long: float}> $runs @return list<array{across: bool, at: float, long: float}> */
    private static function joined(array $runs): array
    {
        $out = [];
        foreach ($runs as $run) {
            $last = array_key_last($out);
            if (null !== $last && $out[$last]['across'] === $run['across']) {
                $out[$last] = self::mean($out[$last], $run);
            } else {
                $out[] = $run;
            }
        }
        if (\count($out) > 1 && $out[0]['across'] === $out[\count($out) - 1]['across']) {
            $out[0] = self::mean($out[0], array_pop($out));
        }

        return $out;
    }

    private static function mean(array $a, array $b): array
    {
        $long = $a['long'] + $b['long'];

        return ['across' => $a['across'], 'at' => ($a['at'] * $a['long'] + $b['at'] * $b['long']) / $long, 'long' => $long];
    }

    /** Murs qui alternent, se ferment et ne se touchent qu'aux angles */
    private static function closed(array $c): bool
    {
        $n = \count($c);
        if ($n < 4 || $n % 2) {
            return false;
        }
        $box = [];
        for ($i = 0; $i < $n; ++$i) {
            [$a, $b] = [$c[$i], $c[($i + 1) % $n]];
            $across = abs($a[1] - $b[1]) < 0.001;
            if ($across === abs($a[0] - $b[0]) < 0.001 || (0 < $i && $across === $box[$i - 1][4])) {
                return false;
            }
            $box[] = [min($a[0], $b[0]), min($a[1], $b[1]), max($a[0], $b[0]), max($a[1], $b[1]), $across];
        }
        for ($i = 0; $i < $n; ++$i) {
            for ($j = $i + 2; $j < $n; ++$j) {
                if (0 === $i && $j === $n - 1) {
                    continue;
                }
                if ($box[$i][0] <= $box[$j][2] && $box[$j][0] <= $box[$i][2] && $box[$i][1] <= $box[$j][3] && $box[$j][1] <= $box[$i][3]) {
                    return false;
                }
            }
        }

        return true;
    }

    private static function clockwise(array $c): array
    {
        $area = 0.0;
        foreach ($c as $i => $a) {
            $b = $c[($i + 1) % \count($c)];
            $area += $a[0] * $b[1] - $b[0] * $a[1];
        }

        return $area > 0 ? $c : array_reverse($c);
    }

    /** @param list<array{float, float}> $walls */
    public static function contains(array $walls, float $x, float $y): bool
    {
        $in = false;
        foreach ($walls as $i => $a) {
            $b = $walls[($i + 1) % \count($walls)];
            if (($a[1] > $y) !== ($b[1] > $y) && $x < $a[0]) {
                $in = !$in;
            }
        }

        return $in;
    }
}
