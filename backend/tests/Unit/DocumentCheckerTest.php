<?php

namespace App\Tests\Unit;

use App\Entity\Article;
use App\Entity\Cafe;
use App\Entity\CashClosure;
use App\Entity\Invoice;
use App\Entity\InvoiceLine;
use App\Entity\Product;
use App\Entity\SaleLine;
use App\Entity\Supplier;
use App\Enum\Unit;
use App\Service\Document\DocumentChecker;
use App\Service\Document\Issue;
use PHPUnit\Framework\TestCase;

final class DocumentCheckerTest extends TestCase
{
    private Cafe $cafe;

    protected function setUp(): void
    {
        $this->cafe = new Cafe('Test');
    }

    public function testCoherentInvoiceHasNoIssue(): void
    {
        self::assertSame([], (new DocumentChecker())->checkInvoice($this->invoice()));
    }

    public function testFlagsLineTotalsHeaderTotalsAndStampDuty(): void
    {
        $invoice = $this->invoice();
        // 2 × 32,000 ≠ 60,000 ; HT 100,000 ≠ somme ; HT + TVA + timbre ≠ TTC
        $invoice->addLine((new InvoiceLine('Lait 1 L', 2, 'u', 32_000, 60_000))->mapTo($this->product(), 1000));
        $invoice->setTotals(100_000, 19_000, 1_000, 119_000);

        $fields = $this->fields((new DocumentChecker())->checkInvoice($invoice));
        self::assertContains('lines.1.total', $fields);
        self::assertContains('totalExclTax', $fields);
        self::assertContains('totalInclTax', $fields);
    }

    public function testFlagsUncertainFieldsAndMissingMapping(): void
    {
        $invoice = $this->invoice();
        $invoice->setConfidence(['number' => 0.4, 'issuedOn' => 0.99]);
        $invoice->addLine(new InvoiceLine('Sucre', 1, 'kg', 2_000, 2_000, ['quantity' => 0.5]));
        $invoice->setTotals(66_000, 12_540, 1_000, 79_540);

        $fields = $this->fields((new DocumentChecker())->checkInvoice($invoice));
        self::assertContains('number', $fields);
        self::assertNotContains('issuedOn', $fields);
        self::assertContains('lines.1.quantity', $fields);
        self::assertContains('lines.1.product', $fields);
    }

    public function testToleratesRounding(): void
    {
        $invoice = $this->invoice();
        $invoice->setTotals(64_005, 12_160, 1_000, 77_160);
        self::assertSame([], (new DocumentChecker())->checkInvoice($invoice));
    }

    public function testClosureTotalIsCheckedAgainstSales(): void
    {
        $article = (new Article($this->cafe, 'Expresso'))->setIngredient($this->product(), 14);
        $closure = (new CashClosure($this->cafe))
            ->setBusinessDate(new \DateTimeImmutable('2026-12-01'))
            ->setAmounts(100_000, 70_000, 30_000)
            ->addLine((new SaleLine('EXPRESSO', 40, 80_000))->setArticle($article));

        self::assertSame(['totalCollected'], $this->fields((new DocumentChecker())->checkClosure($closure)));

        $closure->setAmounts(80_000, 50_000, 20_000);
        self::assertSame(['cashAmount'], $this->fields((new DocumentChecker())->checkClosure($closure)));
    }

    public function testClosureFlagsUnknownArticlesAndMissingRecipes(): void
    {
        $closure = (new CashClosure($this->cafe))
            ->setBusinessDate(new \DateTimeImmutable('2026-12-01'))
            ->addLine(new SaleLine('INCONNU', 2))
            ->addLine((new SaleLine('CROISSANT', 3))->setArticle(new Article($this->cafe, 'Croissant')));

        self::assertSame(['lines.0.article', 'lines.1.article'], $this->fields((new DocumentChecker())->checkClosure($closure)));
    }

    private function invoice(): Invoice
    {
        $invoice = (new Invoice($this->cafe))
            ->setSupplier(new Supplier($this->cafe, 'Torréfaction du Sud'))
            ->setNumber('F-2026-118')
            ->setIssuedOn(new \DateTimeImmutable('2026-12-01'));
        $invoice->addLine((new InvoiceLine('Café grain Lavazza 1 kg', 2, 'u', 32_000, 64_000))->mapTo($this->product(), 1000));
        // HT 64,000 + TVA 19 % 12,160 + timbre 1,000 = 77,160
        $invoice->setTotals(64_000, 12_160, 1_000, 77_160);

        return $invoice;
    }

    private function product(): Product
    {
        return new Product($this->cafe, 'Café en grain', Unit::Gram);
    }

    /** @param list<Issue> $issues */
    private function fields(array $issues): array
    {
        return array_map(static fn (Issue $i) => $i->field, $issues);
    }
}
