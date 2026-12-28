<?php

namespace App\Tests\Unit;

use App\Entity\Article;
use App\Entity\Cafe;
use App\Service\Menu\TimedPrices;
use PHPUnit\Framework\TestCase;

final class TimedPricesTest extends TestCase
{
    private function article(array ...$rules): Article
    {
        $cafe = new Cafe('Café');
        $cafe->setPriceRules(array_map(static fn (array $r) => $r + ['id' => 'a', 'name' => 'Règle', 'days' => [1, 2, 3, 4, 5], 'from' => '16:00', 'to' => '19:00', 'percent' => -20, 'categories' => [], 'articles' => []], $rules));

        return (new Article($cafe, 'Jus', 4_500))->setCategory('Boissons');
    }

    private static function at(string $when): \DateTimeImmutable
    {
        return new \DateTimeImmutable($when);
    }

    public function testThePriceChangesOnlyDuringItsHoursAndDays(): void
    {
        $a = $this->article([]);
        // Lundi 28 décembre 2026
        self::assertSame(4_500, TimedPrices::price($a, self::at('2026-12-28 15:59')));
        self::assertSame(3_600, TimedPrices::price($a, self::at('2026-12-28 16:00')));
        self::assertSame(4_500, TimedPrices::price($a, self::at('2026-12-28 19:00')));
        self::assertSame(4_500, TimedPrices::price($a, self::at('2026-12-27 17:00')));
    }

    public function testAnEveningRuleGoesPastMidnight(): void
    {
        // Samedi soir, jusqu'à 2 h le dimanche
        $a = $this->article(['days' => [6], 'from' => '22:00', 'to' => '02:00', 'percent' => 15]);
        self::assertSame(5_200, TimedPrices::price($a, self::at('2026-12-26 23:30')));
        self::assertSame(5_200, TimedPrices::price($a, self::at('2026-12-27 01:59')));
        self::assertSame(4_500, TimedPrices::price($a, self::at('2026-12-27 02:00')));
        self::assertSame(4_500, TimedPrices::price($a, self::at('2026-12-26 01:00')));
        // Dimanche soir, jusqu'au lundi matin
        self::assertSame(5_200, TimedPrices::price($this->article(['days' => [7], 'from' => '22:00', 'to' => '02:00', 'percent' => 15]), self::at('2026-12-28 01:00')));
    }

    public function testTheFirstMatchingRuleWins(): void
    {
        $a = $this->article(['categories' => ['Plats'], 'percent' => -50], ['categories' => ['Boissons'], 'percent' => -10], ['percent' => -30]);
        self::assertSame(4_050, TimedPrices::price($a, self::at('2026-12-28 17:00')));
        self::assertCount(2, TimedPrices::schedule($a));
    }
}
