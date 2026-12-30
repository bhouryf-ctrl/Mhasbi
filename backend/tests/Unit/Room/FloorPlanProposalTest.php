<?php

namespace App\Tests\Unit\Room;

use App\Service\Room\FloorPlanProposal;
use App\Service\Room\RoomWalls;
use PHPUnit\Framework\TestCase;

final class FloorPlanProposalTest extends TestCase
{
    private static function data(array $tables, array $corners = [], string $mean = 'table'): array
    {
        return ['readable' => true, 'numbersMean' => $mean, 'corners' => $corners, 'landmarks' => [],
            'tables' => array_map(static fn (array $t) => ['x' => $t[0], 'y' => $t[1], 'w' => 50, 'h' => 50, 'shape' => 'round', 'text' => $t[2] ?? null, 'seats' => 4, 'confidence' => 0.95], $tables)];
    }

    public function testPhotoTakenAtAnAngleIsStraightened(): void
    {
        // Trois tables alignées dans la salle, vues de biais ; les coins ramènent la ligne à l'horizontale
        $corners = [['x' => 100, 'y' => 100], ['x' => 900, 'y' => 200], ['x' => 900, 'y' => 800], ['x' => 100, 'y' => 700]];
        $result = FloorPlanProposal::from(1000, 1000, self::data([[200, 262.5, '1'], [500, 300, '2'], [800, 337.5, '3']], $corners));
        $y = array_column($result['tables'], 'y');
        self::assertLessThan(0.15, max($y) - min($y));
        self::assertSame([1, 2, 3], array_column($result['tables'], 'number'));
        // Coins absurdes (croisés) : on s'en passe, les tables restent
        $crossed = [$corners[0], $corners[2], $corners[1], $corners[3]];
        self::assertCount(3, FloorPlanProposal::from(1000, 1000, self::data([[200, 260, '1'], [500, 300, '2'], [800, 340, '3']], $crossed))['tables']);
    }

    public function testNumbersCanBeSeats(): void
    {
        $result = FloorPlanProposal::from(1000, 1000, self::data([[100, 100, '2'], [300, 100, '6'], [500, 100, '6']], mean: 'seats'));
        self::assertSame([2, 6, 6], array_column($result['tables'], 'seats'));
        self::assertSame([null, null, null], array_column($result['tables'], 'number'));
        self::assertSame([null, null, null], array_column($result['tables'], 'doubt'));
    }

    public function testWallsDrawnByHandBecomeSquare(): void
    {
        // Un L aux traits de travers ; la salle n'est pas un rectangle, il n'y a donc pas de coins
        $walls = array_map(static fn (array $p) => ['x' => $p[0], 'y' => $p[1]], [[100, 104], [702, 98], [698, 300], [404, 306], [398, 602], [96, 598]]);
        $tables = self::data([[200, 200, '1'], [350, 200, '2'], [600, 200, '3'], [200, 500, '4']]);
        $result = FloorPlanProposal::from(800, 700, ['walls' => $walls] + $tables);
        $w = $result['walls'];
        self::assertCount(6, $w);
        foreach ($w as $i => $a) {
            $b = $w[($i + 1) % 6];
            self::assertTrue(($a[0] === $b[0]) !== ($a[1] === $b[1]), 'angles droits');
        }
        self::assertSame([0.125, 0.1486], $result['outline'][0]);
        // Les tables gardent leur place entre les murs
        self::assertTrue(RoomWalls::contains($w, $result['tables'][3]['x'] + .5, $result['tables'][3]['y'] + .5));
        self::assertFalse(RoomWalls::contains($w, $result['tables'][2]['x'] + .5, $result['tables'][3]['y'] + .5));

        // Contour qui laisse les tables dehors, qui se croise ou hors de l'image : on s'en passe, les tables restent
        foreach ([[[0, 0], [90, 0], [90, 90], [0, 90]], [[100, 100], [700, 100], [700, 600], [400, 600], [400, 50], [100, 50]], [[0, 0], [900, 0], [900, 900], [0, 900]], [[1, 1], [2, 2]]] as $bad) {
            $result = FloorPlanProposal::from(800, 700, ['walls' => array_map(static fn (array $p) => ['x' => $p[0], 'y' => $p[1]], $bad)] + $tables);
            self::assertSame([null, null, 4], [$result['walls'], $result['outline'], \count($result['tables'])]);
        }
    }

    public function testBrokenAnswersNeverBreakAnything(): void
    {
        self::assertNull(FloorPlanProposal::from(1000, 1000, []));
        self::assertNull(FloorPlanProposal::from(1000, 1000, ['readable' => true, 'tables' => 'oups']));
        self::assertNull(FloorPlanProposal::from(1000, 1000, ['readable' => true, 'tables' => [['x' => 'a'], ['x' => -5, 'y' => 1, 'w' => 1, 'h' => 1], ['x' => 5, 'y' => 1, 'w' => 900, 'h' => 1]]]));
        self::assertCount(1, FloorPlanProposal::from(1000, 1000, ['readable' => true, 'tables' => [['x' => 5, 'y' => 5, 'w' => 4, 'h' => 4]]])['tables']);
        // Grande salle très étalée : tout tient dans le plan
        $many = [];
        for ($i = 0; $i < 250; ++$i) {
            $many[] = [30 + 60 * ($i % 100), 30 + 60 * intdiv($i, 100), (string) ($i + 1)];
        }
        $tables = FloorPlanProposal::from(6000, 1000, self::data($many))['tables'];
        self::assertCount(200, $tables);
        self::assertLessThanOrEqual(39, max(array_column($tables, 'x')));
    }
}
