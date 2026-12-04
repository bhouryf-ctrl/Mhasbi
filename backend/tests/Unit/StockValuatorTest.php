<?php

namespace App\Tests\Unit;

use App\Entity\Cafe;
use App\Entity\Product;
use App\Enum\Unit;
use App\Enum\ValuationMethod;
use App\Service\Stock\StockValuator;
use PHPUnit\Framework\Attributes\DataProvider;
use PHPUnit\Framework\TestCase;

final class StockValuatorTest extends TestCase
{
    private StockValuator $valuator;

    protected function setUp(): void
    {
        $this->valuator = new StockValuator();
    }

    /** Deux lots de café : 1 kg à 30 millimes/g puis 1 kg à 40 millimes/g ; sortie de 1,5 kg. */
    public static function methods(): iterable
    {
        // PEPS : 1 000 g × 30 + 500 g × 40
        yield 'PEPS' => [ValuationMethod::Fifo, 50_000, 500 * 40];
        // DEPS : 1 000 g × 40 + 500 g × 30
        yield 'DEPS' => [ValuationMethod::Lifo, 55_000, 500 * 30];
        // CMUP : coût moyen 35 → 1 500 × 35 ; il reste 500 g × 35
        yield 'CMUP' => [ValuationMethod::WeightedAverage, 52_500, 500 * 35];
    }

    #[DataProvider('methods')]
    public function testConsumptionIsValuedAccordingToMethod(ValuationMethod $method, int $expectedCost, int $expectedStockValue): void
    {
        $coffee = $this->product();
        $this->valuator->receive($coffee, 1000, 30.0, new \DateTimeImmutable('2026-11-01'));
        $this->valuator->receive($coffee, 1000, 40.0, new \DateTimeImmutable('2026-11-10'));

        self::assertSame($expectedCost, $this->valuator->consume($coffee, 1500, $method));
        self::assertSame(500, $coffee->getQuantity());
        self::assertSame($expectedStockValue, $this->valuator->stockValue($coffee, $method));
        $this->assertLotsMatchStock($coffee);
    }

    public function testWeightedAverageIsRecomputedOnEachReceipt(): void
    {
        $milk = $this->product(Unit::Milliliter);
        $this->valuator->receive($milk, 6000, 1.5, new \DateTimeImmutable('2026-11-01'));
        $this->valuator->consume($milk, 3000, ValuationMethod::WeightedAverage);
        $this->valuator->receive($milk, 3000, 2.0, new \DateTimeImmutable('2026-11-02'));

        // (3 000 × 1,5 + 3 000 × 2) / 6 000
        self::assertEqualsWithDelta(1.75, $milk->getAverageCost(), 1e-9);
        self::assertSame(2.0, $milk->getLastCost());
    }

    public function testSellingMoreThanStockGoesNegativeAndUsesLastCost(): void
    {
        $coffee = $this->product();
        $this->valuator->receive($coffee, 100, 30.0, new \DateTimeImmutable('2026-11-01'));

        self::assertSame(150 * 30, $this->valuator->consume($coffee, 150, ValuationMethod::Fifo));
        self::assertSame(-50, $coffee->getQuantity());
        self::assertSame(0, $this->valuator->stockValue($coffee, ValuationMethod::Fifo));
        $this->assertLotsMatchStock($coffee);
    }

    public function testReceiptAfterNegativeStockFirstCoversTheShortfall(): void
    {
        $coffee = $this->product();
        $this->valuator->receive($coffee, 100, 30.0, new \DateTimeImmutable('2026-11-01'));
        $this->valuator->consume($coffee, 150, ValuationMethod::Fifo);
        $this->valuator->receive($coffee, 1000, 40.0, new \DateTimeImmutable('2026-11-02'));

        self::assertSame(950, $coffee->getQuantity());
        $this->assertLotsMatchStock($coffee);
        self::assertSame(950 * 40, $this->valuator->stockValue($coffee, ValuationMethod::Fifo));
    }

    public function testReceiptSmallerThanShortfallCreatesNoLot(): void
    {
        $coffee = $this->product();
        $this->valuator->receive($coffee, 100, 30.0, new \DateTimeImmutable('2026-11-01'));
        $this->valuator->consume($coffee, 300, ValuationMethod::Fifo);

        self::assertNull($this->valuator->receive($coffee, 150, 30.0, new \DateTimeImmutable('2026-11-02')));
        self::assertSame(-50, $coffee->getQuantity());
        $this->assertLotsMatchStock($coffee);
    }

    public function testRejectsNonPositiveQuantities(): void
    {
        $this->expectException(\InvalidArgumentException::class);
        $this->valuator->consume($this->product(), 0, ValuationMethod::Fifo);
    }

    private function product(Unit $unit = Unit::Gram): Product
    {
        return new Product(new Cafe('Test'), 'Café en grain', $unit);
    }

    private function assertLotsMatchStock(Product $product): void
    {
        $remaining = 0;
        foreach ($product->getLots() as $lot) {
            $remaining += $lot->getRemainingQuantity();
        }
        self::assertSame(max(0, $product->getQuantity()), $remaining, 'Les lots restants doivent égaler le stock positif.');
    }
}
