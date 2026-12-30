<?php

namespace App\Service\Room;

use App\Entity\DiningTable;

/**
 * Met au propre ce que l'IA a lu sur un plan : positions ramenées dans la grille du plan de salle (photo prise de
 * biais redressée), doublons et valeurs impossibles écartés, doutes signalés. Rien n'est enregistré ici.
 */
final class FloorPlanProposal
{
    /** En dessous, la table est montrée « à vérifier » */
    private const SURE = 0.8;
    private const MAX_TABLES = 200;

    /**
     * @param array<string, mixed> $data
     *
     * @return array{numbersMean: string, tables: list<array<string, mixed>>, landmarks: list<array<string, mixed>>, walls: list<array{float, float}>|null, outline: list<array{float, float}>|null}|null null : aucune table
     */
    public static function from(int $width, int $height, array $data): ?array
    {
        if (true !== ($data['readable'] ?? false)) {
            return null;
        }
        $boxes = [];
        foreach (self::rows($data['tables'] ?? null) as $t) {
            $box = self::box($t, $width, $height);
            if (null === $box || \count($boxes) >= self::MAX_TABLES || self::known($box, $boxes)) {
                continue;
            }
            $boxes[] = $box + ['raw' => $t];
        }
        if ([] === $boxes) {
            return null;
        }
        $outline = self::outline(self::rows($data['walls'] ?? null), $width, $height);
        [$map, $w, $h] = self::straighten(self::rows($data['corners'] ?? null), $width, $height, $boxes, $outline);
        $points = array_map(static fn (array $b) => $map($b['x'], $b['y']), $boxes);
        $sizes = [];
        foreach ($boxes as $b) {
            [$x1, $y1] = $map($b['x'] - $b['w'] / 2, $b['y'] - $b['h'] / 2);
            [$x2, $y2] = $map($b['x'] + $b['w'] / 2, $b['y'] + $b['h'] / 2);
            $sizes[] = [abs($x2 - $x1), abs($y2 - $y1)];
        }
        $scale = self::scale($points, $sizes, max($w, $h));

        $mean = \in_array($data['numbersMean'] ?? null, ['table', 'seats'], true) ? $data['numbersMean'] : 'none';
        $seen = $tables = [];
        foreach ($boxes as $i => $b) {
            $t = $b['raw'];
            $text = \is_string($t['text'] ?? null) ? mb_substr(trim($t['text']), 0, 40) : '';
            $printed = 1 === preg_match('/^\D{0,6}?(\d{1,3})$/u', $text, $m) && (int) $m[1] > 0 ? (int) $m[1] : null;
            $number = 'table' === $mean ? $printed : null;
            $seats = 'seats' === $mean && null !== $printed && $printed <= 99 ? $printed : (\is_int($t['seats'] ?? null) && $t['seats'] > 0 && $t['seats'] <= 99 ? $t['seats'] : null);
            $doubt = match (true) {
                (float) (is_numeric($t['confidence'] ?? null) ? $t['confidence'] : 0) < self::SURE => 'unsure',
                null !== $number && isset($seen[$number]) => 'duplicate',
                'table' === $mean && null === $number => 'number',
                default => null,
            };
            if (null !== $number) {
                $seen[$number] = true;
            }
            [$tw, $th] = [$sizes[$i][0], $sizes[$i][1]];
            $long = max($tw, $th) > 1.35 * min($tw, $th);
            $max = DiningTable::PLAN_SIZE - 1;
            $tables[] = [
                'x' => round(max(0, min($max, $points[$i][0] * $scale - 0.5)), 1),
                'y' => round(max(0, min($max, $points[$i][1] * $scale - 0.5)), 1),
                'shape' => 'round' === ($t['shape'] ?? null) ? DiningTable::ROUND : ($long ? DiningTable::LONG : DiningTable::SQUARE),
                'rotated' => 'round' !== ($t['shape'] ?? null) && $long && $th > $tw,
                'number' => 'duplicate' === $doubt ? null : $number, 'printed' => $printed, 'label' => null === $printed && '' !== $text ? $text : null, 'seats' => $seats, 'doubt' => $doubt,
                // Place sur l'image, de 0 à 1, pour l'entourer sur la photo
                'box' => [round($b['x'] / $width, 4), round($b['y'] / $height, 4), round($b['w'] / $width, 4), round($b['h'] / $height, 4)],
            ];
        }

        $landmarks = [];
        foreach (\array_slice(self::rows($data['landmarks'] ?? null), 0, 20) as $l) {
            $box = self::box($l, $width, $height, 1.0);
            if (null === $box || !\in_array($l['type'] ?? null, RoomPlan::LANDMARKS, true)) {
                continue;
            }
            [$x1, $y1] = $map($box['x'] - $box['w'] / 2, $box['y'] - $box['h'] / 2);
            [$x2, $y2] = $map($box['x'] + $box['w'] / 2, $box['y'] + $box['h'] / 2);
            $x = max(0, min($max, min($x1, $x2) * $scale));
            $y = max(0, min($max, min($y1, $y2) * $scale));
            $landmarks[] = ['type' => $l['type'], 'x' => round($x, 1), 'y' => round($y, 1),
                'w' => round(max(0.4, min(DiningTable::PLAN_SIZE - $x, abs($x2 - $x1) * $scale)), 1), 'h' => round(max(0.4, min(DiningTable::PLAN_SIZE - $y, abs($y2 - $y1) * $scale)), 1)];
        }

        $walls = [] === $outline ? null : RoomWalls::square(array_map(static function (array $p) use ($map, $scale): array {
            [$x, $y] = $map(...$p);

            return [max(-1, min(DiningTable::PLAN_SIZE + 1, $x * $scale)), max(-1, min(DiningTable::PLAN_SIZE + 1, $y * $scale))];
        }, $outline));
        // Des murs qui laissent des tables dehors ont été mal lus
        if (null !== $walls) {
            $inside = array_filter($tables, static fn (array $t) => RoomWalls::contains($walls, $t['x'] + 0.5, $t['y'] + 0.5));
            $walls = \count($inside) >= 0.8 * \count($tables) ? $walls : null;
        }

        return ['numbersMean' => $mean, 'tables' => $tables, 'landmarks' => $landmarks, 'walls' => $walls,
            // Le trait suivi sur l'image, de 0 à 1, pour le montrer sur la photo
            'outline' => null === $walls ? null : array_map(static fn (array $p) => [round($p[0] / $width, 4), round($p[1] / $height, 4)], $outline)];
    }

    /** @return list<array<string, mixed>> */
    private static function rows(mixed $value): array
    {
        return \is_array($value) ? array_values(array_filter($value, 'is_array')) : [];
    }

    /** @return list<array{float, float}> angles des murs relevés sur l'image ; vide : pas de contour utilisable */
    private static function outline(array $rows, int $width, int $height): array
    {
        $out = [];
        foreach ($rows as $p) {
            if (!is_numeric($p['x'] ?? null) || !is_numeric($p['y'] ?? null) || $p['x'] < 0 || $p['x'] > $width || $p['y'] < 0 || $p['y'] > $height) {
                return [];
            }
            $out[] = [(float) $p['x'], (float) $p['y']];
        }

        return \count($out) >= 4 && \count($out) <= RoomWalls::MAX_CORNERS ? $out : [];
    }

    /** @return array{x: float, y: float, w: float, h: float}|null null : hors de l'image ou taille impossible */
    private static function box(array $t, int $width, int $height, float $largest = 0.5): ?array
    {
        foreach (['x', 'y', 'w', 'h'] as $k) {
            if (!\is_int($t[$k] ?? null) && !\is_float($t[$k] ?? null)) {
                return null;
            }
        }
        if ($t['x'] < 0 || $t['x'] > $width || $t['y'] < 0 || $t['y'] > $height || $t['w'] <= 0 || $t['h'] <= 0 || $t['w'] > $largest * $width || $t['h'] > $largest * $height) {
            return null;
        }

        return ['x' => (float) $t['x'], 'y' => (float) $t['y'], 'w' => (float) $t['w'], 'h' => (float) $t['h']];
    }

    /** Même table relevée deux fois : les deux boîtes se recouvrent en grande partie */
    private static function known(array $box, array $boxes): bool
    {
        foreach ($boxes as $b) {
            $w = min($box['x'] + $box['w'] / 2, $b['x'] + $b['w'] / 2) - max($box['x'] - $box['w'] / 2, $b['x'] - $b['w'] / 2);
            $h = min($box['y'] + $box['h'] / 2, $b['y'] + $b['h'] / 2) - max($box['y'] - $box['h'] / 2, $b['y'] - $b['h'] / 2);
            if ($w > 0 && $h > 0 && $w * $h > 0.5 * min($box['w'] * $box['h'], $b['w'] * $b['h'])) {
                return true;
            }
        }

        return false;
    }

    /**
     * Passage de l'image au plan : les quatre coins de la salle deviennent un rectangle. Sans coins utilisables,
     * l'image est gardée telle quelle, recadrée sur les tables et les murs.
     *
     * @param list<array{float, float}> $outline
     *
     * @return array{callable(float, float): array{float, float}, float, float}
     */
    private static function straighten(array $corners, int $width, int $height, array $boxes, array $outline): array
    {
        $c = [];
        foreach ($corners as $p) {
            if (is_numeric($p['x'] ?? null) && is_numeric($p['y'] ?? null)) {
                $c[] = [(float) $p['x'], (float) $p['y']];
            }
        }
        if (4 === \count($c) && self::convex($c, $width * $height)) {
            $side = static fn (int $a, int $b) => hypot($c[$a][0] - $c[$b][0], $c[$a][1] - $c[$b][1]);
            $w = ($side(0, 1) + $side(3, 2)) / 2;
            $h = ($side(0, 3) + $side(1, 2)) / 2;
            $map = self::homography($c, [[0, 0], [$w, 0], [$w, $h], [0, $h]]);
            // Coins justes : les tables sont dans la salle. Sinon ils ont été mal lus, on s'en passe
            $inside = array_filter($boxes, static function (array $b) use ($map, $w, $h): bool {
                [$x, $y] = $map($b['x'], $b['y']);

                return $x > -0.1 * $w && $x < 1.1 * $w && $y > -0.1 * $h && $y < 1.1 * $h;
            });
            if (\count($inside) === \count($boxes)) {
                return [$map, $w, $h];
            }
        }
        $left = min([...array_map(static fn ($b) => $b['x'] - $b['w'], $boxes), ...array_column($outline, 0)]);
        $top = min([...array_map(static fn ($b) => $b['y'] - $b['h'], $boxes), ...array_column($outline, 1)]);
        $right = max([...array_map(static fn ($b) => $b['x'] + $b['w'], $boxes), ...array_column($outline, 0)]);
        $bottom = max([...array_map(static fn ($b) => $b['y'] + $b['h'], $boxes), ...array_column($outline, 1)]);

        return [static fn (float $x, float $y): array => [$x - $left, $y - $top], $right - $left, $bottom - $top];
    }

    private static function convex(array $c, float $area): bool
    {
        $sum = 0;
        for ($i = 0; $i < 4; ++$i) {
            [$a, $b, $d] = [$c[$i], $c[($i + 1) % 4], $c[($i + 2) % 4]];
            if (($b[0] - $a[0]) * ($d[1] - $b[1]) - ($b[1] - $a[1]) * ($d[0] - $b[0]) <= 0) {
                return false;
            }
            $sum += $a[0] * $b[1] - $b[0] * $a[1];
        }

        return $sum / 2 > 0.1 * $area;
    }

    /** @return callable(float, float): array{float, float} */
    private static function homography(array $from, array $to): callable
    {
        $m = [];
        foreach ($from as $i => [$x, $y]) {
            [$u, $v] = $to[$i];
            $m[] = [$x, $y, 1, 0, 0, 0, -$u * $x, -$u * $y, $u];
            $m[] = [0, 0, 0, $x, $y, 1, -$v * $x, -$v * $y, $v];
        }
        for ($i = 0; $i < 8; ++$i) {
            $p = $i;
            for ($r = $i; $r < 8; ++$r) {
                if (abs($m[$r][$i]) > abs($m[$p][$i])) {
                    $p = $r;
                }
            }
            [$m[$i], $m[$p]] = [$m[$p], $m[$i]];
            $d = 0.0 === (float) $m[$i][$i] ? 1e-12 : $m[$i][$i];
            $m[$i] = array_map(static fn ($v) => $v / $d, $m[$i]);
            for ($r = 0; $r < 8; ++$r) {
                if ($r !== $i) {
                    $f = $m[$r][$i];
                    foreach ($m[$r] as $k => $v) {
                        $m[$r][$k] = $v - $f * $m[$i][$k];
                    }
                }
            }
        }
        $h = array_column($m, 8);

        return static function (float $x, float $y) use ($h): array {
            $w = $h[6] * $x + $h[7] * $y + 1;
            $w = abs($w) < 1e-9 ? 1e-9 : $w;

            return [($h[0] * $x + $h[1] * $y + $h[2]) / $w, ($h[3] * $x + $h[4] * $y + $h[5]) / $w];
        };
    }

    /** Cases par point d'image : une table ordinaire tient dans une case et ses voisines ne la touchent pas. */
    private static function scale(array $points, array $sizes, float $extent): float
    {
        $side = array_map(static fn ($s) => max($s[0], $s[1]), $sizes);
        sort($side);
        $scale = 0.65 / max(1e-6, $side[intdiv(\count($side), 2)]);
        $gaps = [];
        foreach ($points as $i => $a) {
            $near = \INF;
            foreach ($points as $j => $b) {
                if ($i !== $j) {
                    $near = min($near, max(abs($a[0] - $b[0]), abs($a[1] - $b[1])));
                }
            }
            if (is_finite($near) && $near > 0) {
                $gaps[] = $near;
            }
        }
        if ([] !== $gaps) {
            sort($gaps);
            $scale = max($scale, 1.0 / $gaps[intdiv(\count($gaps), 10)]);
        }

        return min($scale, (DiningTable::PLAN_SIZE - 1) / max(1e-6, $extent));
    }
}
