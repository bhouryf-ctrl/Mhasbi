<?php

namespace App\Tests\Unit\Reading;

use App\Service\Reading\ClaudeDocumentReader;
use App\Service\Reading\DocumentReaderFactory;
use App\Service\Reading\HandwritingReader;
use App\Service\Reading\LocalDocumentReader;
use App\Service\Reading\ManualEntryReader;
use App\Service\Reading\ReadingFailed;
use PHPUnit\Framework\TestCase;

final class LocalDocumentReaderTest extends TestCase
{
    /** Programme de remplacement : répond ce qu'on lui dit, après avoir noté la demande. */
    private function reader(string $php): LocalDocumentReader
    {
        return new LocalDocumentReader([\PHP_BINARY, '-r', $php]);
    }

    public function testClosureIsReadWithTheMenuAndTemporaryPhotosAreRemoved(): void
    {
        $seen = tempnam(sys_get_temp_dir(), 'demande');
        $reading = $this->reader('$ask = json_decode(stream_get_contents(STDIN), true); $ask["content"] = file_get_contents($ask["pages"][0]);
            file_put_contents('.var_export($seen, true).', json_encode($ask));
            echo json_encode(["businessDate" => ["value" => "2026-12-28", "confidence" => 0.95], "printedAt" => null, "ticketNumber" => ["value" => "0361", "confidence" => 0.95],
                "totalCollected" => ["value" => 76800, "confidence" => 0.95], "cashAmount" => null, "cardAmount" => null, "gaps" => [[1, 2]],
                "lines" => [["label" => "EXPRESS", "quantity" => 64, "amount" => 76800, "confidence" => 0.95]]]);')
            ->readClosureWithMenu(['photo'], ['EXPRESS' => 1200]);

        $ask = json_decode((string) file_get_contents($seen), true);
        unlink($seen);
        self::assertSame(['ticket', ['EXPRESS' => 1200], 'photo'], [$ask['type'], $ask['menu'], $ask['content']]);
        self::assertFileDoesNotExist($ask['pages'][0]);
        self::assertSame(['2026-12-28', '0361', 76800, null], [$reading->businessDate?->value, $reading->ticketNumber?->value, $reading->totalCollected?->value, $reading->cashAmount]);
        self::assertSame([['label' => 'EXPRESS', 'quantity' => 64, 'amount' => 76800, 'confidence' => 0.95]], $reading->lines);
        self::assertSame([[1, 2]], $reading->gaps);
    }

    public function testInvoiceLineWithoutUnitKeepsEveryField(): void
    {
        $reading = $this->reader('echo json_encode(array_fill_keys(["supplierName", "supplierTaxId", "number", "issuedOn", "totalExclTax", "totalTax", "stampDuty", "totalInclTax"], null) + ["lines" => [[
            "designation" => ["value" => "Thé vert", "confidence" => 0.95], "quantity" => ["value" => 2.5, "confidence" => 0.95], "unit" => null,
            "unitPrice" => ["value" => 11800, "confidence" => 0.3], "total" => ["value" => 29500, "confidence" => 0.95]]]]);')->readInvoice(['photo']);

        self::assertNull($reading->number);
        self::assertSame(['Thé vert', 2.5, null, 11800, 0.3], [$reading->lines[0]['designation']->value, $reading->lines[0]['quantity']->value, $reading->lines[0]['unit']->value, $reading->lines[0]['unitPrice']->value, $reading->lines[0]['unitPrice']->confidence]);
    }

    public function testAnyFailureBecomesManualEntry(): void
    {
        foreach (['fwrite(STDERR, "image illisible"); exit(1);', 'echo "pas du JSON";'] as $php) {
            try {
                $this->reader($php)->readInvoice(['photo']);
                self::fail('La panne doit être signalée.');
            } catch (ReadingFailed $e) {
                self::assertStringStartsWith('Lecture sur le serveur impossible', $e->getMessage());
            }
        }
        $this->expectException(ReadingFailed::class);
        (new LocalDocumentReader(['/programme/absent']))->readClosure(['photo']);
    }

    public function testChoiceOfTheReader(): void
    {
        self::assertInstanceOf(ManualEntryReader::class, DocumentReaderFactory::create('', '', ''));
        self::assertInstanceOf(LocalDocumentReader::class, DocumentReaderFactory::create('', '', '/opt/lecture/bin/python'));
        self::assertInstanceOf(HandwritingReader::class, DocumentReaderFactory::create('', '', '/opt/lecture/bin/python', 'cle'));
        self::assertInstanceOf(ManualEntryReader::class, DocumentReaderFactory::create('', '', '', 'cle'));
        self::assertInstanceOf(ClaudeDocumentReader::class, DocumentReaderFactory::create('cle', '', '/opt/lecture/bin/python'));
    }
}
