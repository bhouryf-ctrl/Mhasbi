<?php

namespace App\Tests\Unit;

use App\Service\Leak\LeakCalculator as L;
use PHPUnit\Framework\TestCase;

final class LeakCalculatorTest extends TestCase
{
    private const COFFEE = 1;
    private const COAL = 2;
    private const MILK = 3;
    private const EXPRESSO = 10;
    private const CHICHA = 11;
    private const CAPPUCCINO = 12;

    private static function cnt(int $product, string $day, int $slot, ?int $qty, int $adjustment = 0, ?string $service = null): array
    {
        return ['product' => $product, 'day' => $day, 'slot' => $slot, 'kind' => 'count', 'qty' => $qty, 'adjustment' => $adjustment, 'service' => $service];
    }

    private static function move(string $kind, int $product, string $day, ?int $slot, int $qty): array
    {
        return ['product' => $product, 'day' => $day, 'slot' => $slot, 'kind' => $kind, 'qty' => $qty];
    }

    /** 100 expressos à 7 g de café : 700 g attendus ; le stock a baissé de 800 g → 100 g non expliqués (14,3 %). */
    public function testExpressoAndCoffeeBeans(): void
    {
        $sales = L::explode([self::EXPRESSO => 100], [self::EXPRESSO => [self::COFFEE => 7]]);
        self::assertSame([self::COFFEE => 700], $sales['byProduct']);

        $rows = L::intervals([
            self::cnt(self::COFFEE, '2026-12-01', 1, 2000, 0, 'Matin'),
            self::move('sale', self::COFFEE, '2026-12-01', 2, 700),
            self::cnt(self::COFFEE, '2026-12-01', 2, 1200, -100, 'Soir'),
        ], [self::COFFEE => 5], [self::COFFEE => 40.0]);

        self::assertCount(2, $rows);
        self::assertSame('Pas de comptage au début de la période', $rows[0]['incomplete']);
        $r = $rows[1];
        self::assertNull($r['incomplete']);
        self::assertSame(700, $r['expected']);
        self::assertSame(800, $r['real']);
        self::assertSame(100, $r['gap']);
        self::assertSame(14.3, $r['gapPct']);
        self::assertSame(4000, $r['gapValue']); // 100 g × 40 millimes = 4 DT
        self::assertSame(L::LEAK, $r['status']); // 14,3 % > 2 × 5 %
        self::assertSame('Soir', $r['service']);
    }

    /** Chicha : 40 chichas à 3 morceaux de charbon = 120 attendus, 126 sortis → 5 %, dans la tolérance. */
    public function testChichaAndCoal(): void
    {
        $sales = L::explode([self::CHICHA => 40], [self::CHICHA => [self::COAL => 3]]);
        $rows = L::intervals([
            self::cnt(self::COAL, '2026-12-01', 1, 500),
            self::move('sale', self::COAL, '2026-12-01', 2, $sales['byProduct'][self::COAL]),
            self::cnt(self::COAL, '2026-12-01', 2, 374, -6),
        ], [self::COAL => 5]);

        self::assertSame(126, $rows[1]['real']);
        self::assertSame(6, $rows[1]['gap']);
        self::assertSame(5.0, $rows[1]['gapPct']);
        self::assertSame(L::NORMAL, $rows[1]['status']);
    }

    /** Saisies en kg et en cl : tout est ramené en g et ml avant le calcul. */
    public function testDifferentUnits(): void
    {
        self::assertSame(1200, L::toBase(1.2, 'kg'));
        self::assertSame(250, L::toBase(25, 'cl'));
        self::assertSame(1500, L::toBase(1.5, 'L'));
        self::assertSame(3, L::toBase(3, 'u'));

        // 30 cappuccinos à 12 cl de lait = 3,6 l attendus ; comptage 10 l puis 6,1 l → 3,9 l sortis
        $sales = L::explode([self::CAPPUCCINO => 30], [self::CAPPUCCINO => [self::MILK => L::toBase(12, 'cl')]]);
        $rows = L::intervals([
            self::cnt(self::MILK, '2026-12-01', 1, L::toBase(10, 'l')),
            self::move('sale', self::MILK, '2026-12-01', 2, $sales['byProduct'][self::MILK]),
            self::cnt(self::MILK, '2026-12-01', 2, L::toBase(6.1, 'l'), -300),
        ], [self::MILK => 5]);

        self::assertSame(3600, $rows[1]['expected']);
        self::assertSame(300, $rows[1]['gap']);
        self::assertSame(8.3, $rows[1]['gapPct']);
        self::assertSame(L::WATCH, $rows[1]['status']); // entre 5 % et 10 %
    }

    public function testUnknownUnitIsRefused(): void
    {
        $this->expectException(\InvalidArgumentException::class);
        L::toBase(1, 'tasse');
    }

    /** Période sans comptage : données incomplètes, pas d'écart inventé. Article sans composition : idem, avec son nom. */
    public function testIncompleteData(): void
    {
        $rows = L::intervals([
            self::move('sale', self::COFFEE, '2026-12-01', 1, 700),
            self::cnt(self::COFFEE, '2026-12-01', 2, 1000, -50),
        ]);
        self::assertCount(1, $rows);
        self::assertSame('Pas de comptage au début de la période', $rows[0]['incomplete']);
        self::assertNull($rows[0]['gap']);
        self::assertNull($rows[0]['status']);

        $sales = L::explode([self::EXPRESSO => 10, 99 => 5], [self::EXPRESSO => [self::COFFEE => 7]]);
        self::assertSame([99], $sales['uncomposed']);

        $rows = L::intervals([
            self::cnt(self::COFFEE, '2026-12-01', 1, 2000),
            self::cnt(self::COFFEE, '2026-12-01', 2, 1900, -30),
        ], [], [], [['day' => '2026-12-01', 'slot' => 2, 'article' => 'Thé à la menthe']]);
        self::assertSame('Articles vendus sans composition : Thé à la menthe', $rows[1]['incomplete']);

        $total = L::total($rows);
        self::assertSame(0, $total['complete']);
        self::assertSame(2, $total['incomplete']);
        self::assertNull($total['status']);
    }

    /** Une perte déclarée (casse) est justifiée : elle est montrée à part et retirée de l'écart. */
    public function testDeclaredLossIsRemovedFromGap(): void
    {
        $rows = L::intervals([
            self::cnt(self::COFFEE, '2026-12-01', 1, 2000),
            self::move('sale', self::COFFEE, '2026-12-01', 2, 700),
            self::move('loss', self::COFFEE, '2026-12-01', 2, 100),
            // le stock attendu tenait déjà compte de la casse : 2000 − 700 − 100 = 1200 ; compté 1180
            self::cnt(self::COFFEE, '2026-12-01', 2, 1180, -20),
        ], [self::COFFEE => 5]);

        $r = $rows[1];
        self::assertSame(820, $r['real']);
        self::assertSame(100, $r['losses']);
        self::assertSame(20, $r['gap']);
        self::assertSame(L::NORMAL, $r['status']); // 2,9 %
    }

    /** Une réception au milieu du service entre dans la consommation réelle (début + réception − fin). */
    public function testReceptionDuringService(): void
    {
        $rows = L::intervals([
            self::cnt(self::COFFEE, '2026-12-01', 1, 500),
            self::move('sale', self::COFFEE, '2026-12-01', 2, 700),
            self::move('purchase', self::COFFEE, '2026-12-01', 2, 1000),
            self::cnt(self::COFFEE, '2026-12-01', 2, 800, 0),
        ]);

        $r = $rows[1];
        self::assertSame(1000, $r['purchases']);
        self::assertSame(700, $r['real']); // 500 + 1000 − 800
        self::assertSame(0, $r['gap']);
        self::assertSame(L::NORMAL, $r['status']);
    }

    /** Sans quantité comptée connue (ancien inventaire), l'écart vient de l'ajustement enregistré. */
    public function testGapFromAdjustmentOnly(): void
    {
        $rows = L::intervals([
            self::cnt(self::COFFEE, '2026-11-30', 900, null),
            self::move('sale', self::COFFEE, '2026-12-01', 1, 500),
            self::cnt(self::COFFEE, '2026-12-01', 900, null, -60),
        ]);
        self::assertSame(560, $rows[1]['real']);
        self::assertSame(60, $rows[1]['gap']);
        self::assertSame(L::LEAK, $rows[1]['status']); // 12 %
    }

    /** Ventes du jour sans service connu (caisse unique) : l'analyse passe à la journée, sans faux écart au service du matin. */
    public function testDaySalesWithoutServiceAreConsolidated(): void
    {
        $events = L::consolidate([
            self::cnt(self::COFFEE, '2026-11-30', 20, 2000, 0, 'Soir'),
            self::cnt(self::COFFEE, '2026-12-01', 10, 1700, -300, 'Matin'),
            self::cnt(self::COFFEE, '2026-12-01', 20, 1300, -400, 'Soir'),
            self::move('sale', self::COFFEE, '2026-12-01', null, 680),
        ]);
        $rows = L::intervals($events);
        self::assertCount(2, $rows);
        self::assertNull($rows[1]['service']);
        self::assertSame(680, $rows[1]['expected']);
        self::assertSame(700, $rows[1]['real']); // 2000 − 1300
        self::assertSame(20, $rows[1]['gap']);
        self::assertSame(L::NORMAL, $rows[1]['status']);
        self::assertSame(-700, $events[1]['adjustment']); // −300 du matin + −400 du soir

        // Sans quantités comptées connues : même écart, grâce aux ajustements cumulés
        $rows = L::intervals(L::consolidate([
            self::cnt(self::COFFEE, '2026-11-30', 20, null),
            self::cnt(self::COFFEE, '2026-12-01', 10, null, -5, 'Matin'),
            self::cnt(self::COFFEE, '2026-12-01', 20, null, -15, 'Soir'),
            self::move('sale', self::COFFEE, '2026-12-01', null, 300),
        ]));
        self::assertSame(20, $rows[1]['gap']);
    }

    public function testStatusThresholdsAndTotals(): void
    {
        self::assertSame(L::NORMAL, L::status(5, 100, 5));
        self::assertSame(L::WATCH, L::status(6, 100, 5));
        self::assertSame(L::WATCH, L::status(10, 100, 5));
        self::assertSame(L::LEAK, L::status(11, 100, 5));
        self::assertSame(L::LEAK, L::status(3, 0, 5)); // rien de vendu mais du stock manque
        self::assertSame(L::NORMAL, L::status(0, 0, 5));
        self::assertSame(L::LEAK, L::worst([L::NORMAL, L::LEAK, L::WATCH]));
        self::assertNull(L::worst([]));
    }
}
