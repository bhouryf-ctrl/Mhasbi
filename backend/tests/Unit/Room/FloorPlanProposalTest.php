<?php

namespace App\Tests\Unit\Room;

use App\Service\Room\FloorPlanProposal;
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
