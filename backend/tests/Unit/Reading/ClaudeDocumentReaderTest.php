<?php

namespace App\Tests\Unit\Reading;

use Anthropic\Client;
use App\Service\Reading\ClaudeDocumentReader;
use App\Service\Reading\ReadingFailed;
use GuzzleHttp\Psr7\Response;
use PHPUnit\Framework\TestCase;
use Psr\Http\Client\ClientInterface;
use Psr\Http\Message\RequestInterface;
use Psr\Http\Message\ResponseInterface;

final class ClaudeDocumentReaderTest extends TestCase
{
    /** @var list<array<string, mixed>> corps des requêtes envoyées */
    private array $sent = [];

    private const JPEG = "\xFF\xD8\xFF\xE0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00\xFF\xD9";

    /** @param list<ResponseInterface> $responses */
    private function reader(array $responses, string $model = ClaudeDocumentReader::DEFAULT_MODEL): ClaudeDocumentReader
    {
        $transport = new class($responses, $this->sent) implements ClientInterface {
            public function __construct(private array $responses, private array &$sent)
            {
            }

            public function sendRequest(RequestInterface $request): ResponseInterface
            {
                $this->sent[] = json_decode((string) $request->getBody(), true);

                return array_shift($this->responses) ?? new Response(500);
            }
        };

        return new ClaudeDocumentReader(new Client(apiKey: 'cle-de-test', requestOptions: ['transporter' => $transport, 'maxRetries' => 0]), $model);
    }

    private static function answer(array $data, string $stop = 'end_turn'): Response
    {
        return new Response(200, ['content-type' => 'application/json'], json_encode([
            'id' => 'msg_1', 'type' => 'message', 'role' => 'assistant', 'model' => 'claude-opus-5-5',
            'content' => [['type' => 'text', 'text' => json_encode($data)]],
            'stop_reason' => $stop, 'stop_sequence' => null,
            'usage' => ['input_tokens' => 10, 'output_tokens' => 10],
        ]));
    }

    private static function v(mixed $value, float $confidence = 0.97): array
    {
        return ['value' => $value, 'confidence' => $confidence];
    }

    public function testInvoiceIsReadAndAmountsConvertedToMillimes(): void
    {
        $reader = $this->reader([self::answer([
            'readable' => true,
            'supplierName' => self::v('Société Laitière du Nord'),
            'supplierTaxId' => self::v('1234567/A/M/000'),
            'number' => self::v('F-2026-118'),
            'issuedOn' => self::v('2026-12-03'),
            'totalExclTax' => self::v(84.0),
            'totalTax' => self::v(15.96),
            'stampDuty' => self::v(1.0),
            'totalInclTax' => self::v(100.96, 0.6),
            'lines' => [
                ['designation' => self::v('Lait 1L'), 'quantity' => self::v(48), 'unit' => self::v(null, 0.2), 'unitPrice' => self::v(1.75), 'total' => self::v(84)],
                ['designation' => self::v(null, 0.1), 'quantity' => self::v(1), 'unit' => self::v(null), 'unitPrice' => self::v(0), 'total' => self::v(0)],
            ],
        ])]);

        $reading = $reader->readInvoice([self::JPEG, '%PDF-1.4 facture page 2']);

        self::assertSame('Société Laitière du Nord', $reading->supplierName->value);
        self::assertSame('2026-12-03', $reading->issuedOn->value);
        self::assertSame(100960, $reading->totalInclTax->value);
        self::assertSame(0.6, $reading->totalInclTax->confidence);
        self::assertSame(1000, $reading->stampDuty->value);
        self::assertCount(1, $reading->lines, 'ligne sans désignation ignorée');
        self::assertSame([48.0, null, 1750, 84000], [$reading->lines[0]['quantity']->value, $reading->lines[0]['unit']->value, $reading->lines[0]['unitPrice']->value, $reading->lines[0]['total']->value]);
        self::assertSame(1.0, $reading->lines[0]['unit']->confidence, 'unité absente : pas signalée comme douteuse');

        // Requête : une image et un PDF, puis la consigne, avec le schéma de réponse
        $request = $this->sent[0];
        self::assertSame('claude-opus-5-5', $request['model']);
        $content = $request['messages'][0]['content'];
        self::assertSame(['image', 'document', 'text'], array_column($content, 'type'));
        self::assertSame('image/jpeg', $content[0]['source']['media_type']);
        self::assertSame('application/pdf', $content[1]['source']['media_type']);
        self::assertSame('json_schema', $request['output_config']['format']['type']);
        self::assertContains('totalInclTax', $request['output_config']['format']['schema']['required']);
        self::assertSame('default', $request['fallbacks']);
    }

    public function testClosureIsRead(): void
    {
        $reading = $this->reader([self::answer([
            'readable' => true,
            'businessDate' => self::v('2026-12-04'),
            'totalCollected' => self::v(1144.3),
            'cashAmount' => self::v(900.3),
            'cardAmount' => self::v(244),
            'printedAt' => self::v('23:58'),
            'ticketNumber' => self::v('Z 128'),
            'lines' => [['label' => 'EXPRESSO', 'quantity' => 252, 'amount' => 378, 'confidence' => 0.97]],
        ])])->readClosure([self::JPEG]);

        self::assertSame(1144300, $reading->totalCollected->value);
        self::assertSame(['EXPRESSO', 252, 378000], [$reading->lines[0]['label'], $reading->lines[0]['quantity'], $reading->lines[0]['amount']]);
        self::assertSame(['Z 128', '23:58'], [$reading->ticketNumber->value, $reading->printedAt->value]);
    }

    public function testLongTicketInSeveralPhotosTellsWhereAPieceMayBeMissing(): void
    {
        $line = static fn (int $i) => ['label' => 'ARTICLE '.$i, 'quantity' => 1, 'amount' => 1.5, 'confidence' => 0.97];
        $reading = $this->reader([self::answer([
            'readable' => true, 'businessDate' => self::v('2026-12-04'), 'totalCollected' => self::v(300), 'cashAmount' => self::v(null, 0), 'cardAmount' => self::v(null, 0),
            'printedAt' => self::v(null, 0), 'ticketNumber' => self::v(null, 0), 'lines' => array_map($line, range(1, 200)),
            // Un numéro de photo inventé est écarté
            'gaps' => [['after' => 1, 'before' => 3], ['after' => 2, 'before' => 9]],
        ])])->readClosure([self::JPEG, self::JPEG, self::JPEG]);

        self::assertCount(200, $reading->lines);
        self::assertSame([[1, 3]], $reading->gaps);
        self::assertSame(32000, $this->sent[0]['max_tokens']);
        self::assertCount(4, $this->sent[0]['messages'][0]['content']);
    }

    public function testUnreadablePhotoGivesAnEmptyReading(): void
    {
        $empty = array_fill_keys(['supplierName', 'supplierTaxId', 'number', 'issuedOn', 'totalExclTax', 'totalTax', 'stampDuty', 'totalInclTax'], self::v(null, 0));
        $reading = $this->reader([self::answer(['readable' => false, 'lines' => []] + $empty)])->readInvoice([self::JPEG]);
        self::assertNull($reading->supplierName);
        self::assertSame([], $reading->lines);
    }

    public function testServiceErrorsBecomeReadingFailures(): void
    {
        $this->expectException(ReadingFailed::class);
        $this->reader([new Response(529, [], '{"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}')])->readInvoice([self::JPEG]);
    }

    public function testTruncatedAnswerIsAFailure(): void
    {
        try {
            $this->reader([self::answer(['readable' => true], 'max_tokens')])->readClosure([self::JPEG]);
            self::fail();
        } catch (ReadingFailed $e) {
            self::assertTrue($e->tooLong);
        }
    }

    public function testUnsupportedFileIsRefusedBeforeAnyCall(): void
    {
        try {
            $this->reader([])->readInvoice(['du texte, pas une photo']);
            self::fail();
        } catch (ReadingFailed) {
            self::assertSame([], $this->sent);
        }
    }

    public function testHaikuIsAskedWithoutFallback(): void
    {
        $this->reader([self::answer(['readable' => false])], 'claude-haiku-5-5')->readInvoice([self::JPEG]);
        $this->reader([self::answer(['readable' => false])])->readInvoice([self::JPEG]);

        self::assertSame('claude-haiku-5-5', $this->sent[0]['model']);
        self::assertArrayNotHasKey('fallbacks', $this->sent[0]);
        self::assertSame('default', $this->sent[1]['fallbacks']);
    }
}
