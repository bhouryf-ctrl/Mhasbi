<?php

namespace App\Tests\Functional;

use Anthropic\Client;
use App\Service\Reading\ClaudeDocumentReader;
use App\Service\Reading\DocumentReader;
use GuzzleHttp\Psr7\Response;
use Psr\Http\Client\ClientInterface;
use Psr\Http\Message\RequestInterface;
use Psr\Http\Message\ResponseInterface;

/** Lecture automatique branchée sur un faux service Claude : aucun appel réel. */
final class AutomaticReadingTest extends ApiTestCase
{
    private function useReader(ResponseInterface $response): void
    {
        $transport = new class($response) implements ClientInterface {
            public function __construct(private ResponseInterface $response)
            {
            }

            public function sendRequest(RequestInterface $request): ResponseInterface
            {
                return $this->response;
            }
        };
        $this->client->disableReboot();
        static::getContainer()->set(DocumentReader::class, new ClaudeDocumentReader(
            new Client(apiKey: 'cle-de-test', requestOptions: ['transporter' => $transport, 'maxRetries' => 0]),
        ));
    }

    private static function v(mixed $value, float $confidence = 0.98): array
    {
        return ['value' => $value, 'confidence' => $confidence];
    }

    public function testInvoicePhotoIsFilledInAutomatically(): void
    {
        $this->loginAs($this->createCafe());
        $this->useReader(new Response(200, ['content-type' => 'application/json'], json_encode([
            'id' => 'msg_1', 'type' => 'message', 'role' => 'assistant', 'model' => 'claude-opus-5-5',
            'stop_reason' => 'end_turn', 'stop_sequence' => null, 'usage' => ['input_tokens' => 1, 'output_tokens' => 1],
            'content' => [['type' => 'text', 'text' => json_encode([
                'readable' => true,
                'supplierName' => self::v('Torréfaction du Sahel'), 'supplierTaxId' => self::v(null, 0),
                'number' => self::v('F-77'), 'issuedOn' => self::v('2026-12-03'),
                'totalExclTax' => self::v(99), 'totalTax' => self::v(18.81), 'stampDuty' => self::v(1),
                'totalInclTax' => self::v(118.81, 0.5),
                'lines' => [['designation' => self::v('CAFE GRAIN 1 KG'), 'quantity' => self::v(3), 'unit' => self::v('kg'), 'unitPrice' => self::v(33), 'total' => self::v(99)]],
            ])]],
        ])));

        $invoice = $this->upload('/api/invoices');
        $invoice = $this->api('GET', '/api/invoices/'.$invoice['id']);

        self::assertSame('to_verify', $invoice['status']);
        self::assertSame(['Torréfaction du Sahel', 'F-77', '2026-12-03', 118810], [$invoice['readSupplierName'], $invoice['number'], $invoice['issuedOn'], $invoice['totalInclTax']]);
        self::assertSame(['CAFE GRAIN 1 KG', 33000, 99000], [$invoice['lines'][0]['designation'], $invoice['lines'][0]['unitPrice'], $invoice['lines'][0]['total']]);
        // Le total TTC lu avec peu de certitude est signalé au gérant
        self::assertContains('totalInclTax', array_column($invoice['issues'], 'field'));
    }

    public function testServiceOutageNeverBlocksTheDocument(): void
    {
        $this->loginAs($this->createCafe());
        $this->useReader(new Response(529, ['content-type' => 'application/json'], '{"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}'));

        $closure = $this->upload('/api/closures', 1, ['register' => '1', 'businessDate' => '2026-12-02']);
        $closure = $this->api('GET', '/api/closures/'.$closure['id']);

        self::assertSame('to_verify', $closure['status']);
        self::assertSame([], $closure['lines']); // à saisir à la main
    }
}
