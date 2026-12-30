<?php

namespace App\Tests\Unit\Reading;

use App\Service\Reading\DocumentReader;
use App\Service\Reading\HandwritingReader;
use App\Service\Reading\InvoiceReading;
use App\Service\Reading\LocalDocumentReader;
use App\Service\Reading\ReadField;
use App\Service\Reading\ReadingFailed;
use PHPUnit\Framework\TestCase;

final class HandwritingReaderTest extends TestCase
{
    /** @param list<float> $lines certitude de chaque ligne lue gratuitement */
    private static function free(array $lines, ?int $total): LocalDocumentReader
    {
        $v = static fn (mixed $value, float $sure = 0.95) => ['value' => $value, 'confidence' => $sure];
        $answer = array_fill_keys(['supplierTaxId', 'number', 'issuedOn', 'totalExclTax', 'totalTax', 'stampDuty'], null) + [
            'supplierName' => $v('Gratuit'),
            'totalInclTax' => null === $total ? null : $v($total),
            'lines' => array_map(static fn (float $c) => ['designation' => $v('Lait'), 'quantity' => $v(1, $c), 'unit' => null, 'unitPrice' => $v(1000, $c), 'total' => $v(1000, $c)], $lines),
        ];

        return new LocalDocumentReader([\PHP_BINARY, '-r', 'echo '.var_export(json_encode($answer), true).';']);
    }

    public function testPrintedInvoiceNeverLeavesTheServer(): void
    {
        $paid = $this->createMock(DocumentReader::class);
        $paid->expects(self::never())->method('readInvoice');

        self::assertSame('Gratuit', (new HandwritingReader(self::free([0.95, 0.95, 0.3], 3000), $paid))->readInvoice(['photo'])->supplierName?->value);
    }

    public function testUnreadInvoiceGoesToThePaidService(): void
    {
        foreach ([[[], null], [[0.95, 0.95], null], [[], 3000], [[0.3, 0.3, 0.95], 3000]] as [$lines, $total]) {
            $paid = $this->createMock(DocumentReader::class);
            $paid->expects(self::once())->method('readInvoice')->with(['photo'])->willReturn(new InvoiceReading(supplierName: new ReadField('Payant')));

            self::assertSame('Payant', (new HandwritingReader(self::free($lines, $total), $paid))->readInvoice(['photo'])->supplierName?->value);
        }
    }

    public function testFreeReadingStaysWhenThePaidServiceFailsOrReadsNothing(): void
    {
        $down = $this->createStub(DocumentReader::class);
        $down->method('readInvoice')->willThrowException(new ReadingFailed('panne'));
        $blank = $this->createStub(DocumentReader::class);
        $blank->method('readInvoice')->willReturn(new InvoiceReading());

        foreach ([$down, $blank] as $paid) {
            self::assertSame('Gratuit', (new HandwritingReader(self::free([], null), $paid))->readInvoice(['photo'])->supplierName?->value);
        }

        $this->expectExceptionMessageMatches('/^Lecture sur le serveur impossible/');
        (new HandwritingReader(new LocalDocumentReader(['/programme/absent']), $down))->readInvoice(['photo']);
    }

    public function testPaidServiceTakesOverWhenTheServerCannotRead(): void
    {
        $paid = $this->createStub(DocumentReader::class);
        $paid->method('readInvoice')->willReturn(new InvoiceReading(supplierName: new ReadField('Payant')));

        self::assertSame('Payant', (new HandwritingReader(new LocalDocumentReader(['/programme/absent']), $paid))->readInvoice(['photo'])->supplierName?->value);
    }
}
