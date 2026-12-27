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
    private function useReader(ResponseInterface ...$responses): void
    {
        $transport = new class($responses) implements ClientInterface {
            public function __construct(private array $responses)
            {
            }

            public function sendRequest(RequestInterface $request): ResponseInterface
            {
                return \count($this->responses) > 1 ? array_shift($this->responses) : $this->responses[0];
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
        $this->useReader(
            new Response(529, ['content-type' => 'application/json'], '{"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}'),
            new Response(200, ['content-type' => 'application/json'], json_encode([
                'id' => 'msg_3', 'type' => 'message', 'role' => 'assistant', 'model' => 'claude-opus-5-5',
                'stop_reason' => 'end_turn', 'stop_sequence' => null, 'usage' => ['input_tokens' => 1, 'output_tokens' => 1],
                'content' => [['type' => 'text', 'text' => json_encode([
                    'readable' => true, 'businessDate' => self::v('2026-12-02'), 'totalCollected' => self::v(70), 'cashAmount' => self::v(70), 'cardAmount' => self::v(0),
                    'printedAt' => self::v(null, 0), 'ticketNumber' => self::v(null, 0),
                    'lines' => [['label' => 'EXPRESS', 'quantity' => 35, 'amount' => 70, 'confidence' => 0.98]],
                ])]],
            ])),
        );

        $closure = $this->upload('/api/closures', 1, ['register' => '1', 'businessDate' => '2026-12-02']);
        $closure = $this->api('GET', '/api/closures/'.$closure['id']);

        self::assertSame('to_verify', $closure['status']);
        self::assertSame([], $closure['lines']); // à saisir à la main
        self::assertSame('service', $closure['readingError']); // le gérant sait pourquoi

        // Le service revient : la même photo est relue sans être reprise
        $again = $this->api('POST', '/api/closures/'.$closure['id'].'/read');
        self::assertResponseStatusCodeSame(202);
        self::assertSame(['to_verify', null, 70000, 1], [$again['status'], $again['readingError'], $again['totalCollected'], \count($again['lines'])]);

        // Déjà lue : pas de seconde lecture qui écraserait les corrections
        $this->api('POST', '/api/closures/'.$closure['id'].'/read');
        self::assertResponseStatusCodeSame(422);
    }

    public function testPhotosReadPerMonthFollowThePlan(): void
    {
        $owner = $this->createCafe();
        $this->loginAs($owner);
        $em = static::getContainer()->get(\Doctrine\ORM\EntityManagerInterface::class);
        $plan = $em->getRepository(\App\Entity\Plan::class)->findOneBy(['code' => 'pro']);
        $owner->getCafe()->setPlan($plan, new \DateTimeImmutable('+30 days'));
        $em->flush();
        $photos = static::getContainer()->get(\App\Service\Billing\PhotoAllowance::class);
        self::assertSame(['used' => 0, 'limit' => 100], $this->api('GET', '/api/subscription')['photos']);
        self::assertTrue($photos->take($owner->getCafe(), 98));

        // Panne du service : les photos ne sont pas décomptées ; une lecture réussie, si
        $read = static fn () => new Response(200, ['content-type' => 'application/json'], json_encode([
            'id' => 'msg_4', 'type' => 'message', 'role' => 'assistant', 'model' => 'claude-opus-5-5',
            'stop_reason' => 'end_turn', 'stop_sequence' => null, 'usage' => ['input_tokens' => 1, 'output_tokens' => 1],
            'content' => [['type' => 'text', 'text' => json_encode(['readable' => true, 'businessDate' => self::v('2026-12-02'), 'totalCollected' => self::v(70), 'cashAmount' => self::v(70), 'cardAmount' => self::v(0), 'printedAt' => self::v(null, 0), 'ticketNumber' => self::v(null, 0), 'lines' => []])]],
        ]));
        $this->useReader(new Response(500), $read(), $read());
        self::assertSame('service', $this->upload('/api/closures', 1, ['register' => '1', 'businessDate' => '2026-12-02'])['readingError']);
        self::assertSame(98, $photos->used($owner->getCafe()));
        self::assertNull($this->upload('/api/closures', 1, ['register' => '2', 'businessDate' => '2026-12-02'])['readingError']);
        self::assertSame(99, $this->api('GET', '/api/subscription')['photos']['used']);

        // Deux pages alors qu'il en reste une : à remplir à la main, sans appel au service
        $over = $this->upload('/api/closures', 2, ['register' => '3', 'businessDate' => '2026-12-02']);
        self::assertSame(['to_verify', 'limit'], [$over['status'], $over['readingError']]);
        self::assertSame(99, $photos->used($owner->getCafe()));
        $refused = $this->api('POST', '/api/closures/'.$over['id'].'/read');
        self::assertResponseStatusCodeSame(422);
        self::assertStringContainsString('Les 100 photos', $refused['errors'][0]);

        // Passage au Premium : 200 photos, la même photo peut être relue
        $em = static::getContainer()->get(\Doctrine\ORM\EntityManagerInterface::class);
        $em->find(\App\Entity\Cafe::class, $owner->getCafe()->getId())->setPlan($em->getRepository(\App\Entity\Plan::class)->findOneBy(['code' => 'complet']), new \DateTimeImmutable('+30 days'));
        $em->flush();
        self::assertNull($this->api('POST', '/api/closures/'.$over['id'].'/read')['readingError']);
        self::assertSame(['used' => 101, 'limit' => 200], $this->api('GET', '/api/subscription')['photos']);
    }

    public function testEssentialCafeReadsTheTicketButNotTheInvoices(): void
    {
        $owner = $this->createCafe();
        $this->loginAs($owner);
        $em = static::getContainer()->get(\Doctrine\ORM\EntityManagerInterface::class);
        $plan = static fn (string $code) => $em->getRepository(\App\Entity\Plan::class)->findOneBy(['code' => $code]);
        $owner->getCafe()->setPlan($plan('essentiel'), new \DateTimeImmutable('+30 days'));
        $em->flush();
        $photos = static::getContainer()->get(\App\Service\Billing\PhotoAllowance::class);
        $me = $this->api('GET', '/api/me');
        self::assertSame([true, false], [$me['features']['ticket_reading'], $me['features']['photo_reading']]);
        self::assertContains('photo_reading', $me['lockedFeatures']);
        self::assertSame(['used' => 0, 'limit' => 35, 'ownCount' => true], $this->api('GET', '/api/subscription')['tickets']);

        $read = static fn () => new Response(200, ['content-type' => 'application/json'], json_encode([
            'id' => 'msg_5', 'type' => 'message', 'role' => 'assistant', 'model' => 'claude-opus-5-5',
            'stop_reason' => 'end_turn', 'stop_sequence' => null, 'usage' => ['input_tokens' => 1, 'output_tokens' => 1],
            'content' => [['type' => 'text', 'text' => json_encode(['readable' => true, 'businessDate' => self::v('2026-12-02'), 'totalCollected' => self::v(70), 'cashAmount' => self::v(70), 'cardAmount' => self::v(0), 'printedAt' => self::v(null, 0), 'ticketNumber' => self::v(null, 0), 'lines' => []])]],
        ]));
        $this->useReader($read(), $read());
        // Un ticket en deux photos compte pour un ; une facture se remplit à la main, sans appel au service
        self::assertSame(70_000, $this->upload('/api/closures', 2, ['register' => '1', 'businessDate' => '2026-12-02'])['totalCollected']);
        self::assertSame(1, $photos->used($owner->getCafe(), true));
        $invoice = $this->upload('/api/invoices');
        self::assertSame(['to_verify', null, null], [$invoice['status'], $invoice['readingError'], $invoice['totalInclTax']]);
        self::assertSame(0, $photos->used($owner->getCafe()));

        // 35 tickets lus : le suivant se remplit à la main, et le refus parle de tickets
        self::assertTrue($photos->take($owner->getCafe(), 34 * 3, true));
        $over = $this->upload('/api/closures', 1, ['register' => '2', 'businessDate' => '2026-12-02']);
        self::assertSame('limit', $over['readingError']);
        $refused = $this->api('POST', '/api/closures/'.$over['id'].'/read');
        self::assertResponseStatusCodeSame(422);
        self::assertStringContainsString('Les 35 tickets', $refused['errors'][0]);

        // Passage au Pro : le ticket compte dans les 100 photos, qui n'étaient pas entamées
        $em->find(\App\Entity\Cafe::class, $owner->getCafe()->getId())->setPlan($plan('pro'), new \DateTimeImmutable('+30 days'));
        $em->flush();
        self::assertNull($this->api('POST', '/api/closures/'.$over['id'].'/read')['readingError']);
        self::assertSame(['used' => 1, 'limit' => 100, 'ownCount' => false], $this->api('GET', '/api/subscription')['tickets']);
    }

    public function testLostPhotoDoesNotLeaveTheDocumentReadingForever(): void
    {
        $this->loginAs($this->createCafe());
        $this->useReader(new Response(500));
        $storage = $this->createStub(\App\Service\Storage\DocumentStorage::class);
        $storage->method('store')->willReturn('1/perdue.jpg');
        $storage->method('read')->willThrowException(new \RuntimeException('Image introuvable.'));
        static::getContainer()->set(\App\Service\Storage\DocumentStorage::class, $storage);

        $invoice = $this->upload('/api/invoices');

        self::assertSame(['to_verify', 'file'], [$invoice['status'], $invoice['readingError']]);
    }

    public function testIdCardPhotoFillsTheContractFormWithoutBeingKept(): void
    {
        $this->loginAs($this->createCafe());
        $karim = $this->api('POST', '/api/employees', ['name' => 'Karim'])['id'];
        $this->useReader(new Response(200, ['content-type' => 'application/json'], json_encode([
            'id' => 'msg_2', 'type' => 'message', 'role' => 'assistant', 'model' => 'claude-opus-5-5',
            'stop_reason' => 'end_turn', 'stop_sequence' => null, 'usage' => ['input_tokens' => 1, 'output_tokens' => 1],
            'content' => [['type' => 'text', 'text' => json_encode([
                'readable' => true,
                'name' => self::v('كريم بن صالح المثال'), 'cin' => self::v('0123456'), 'birthDate' => self::v('1999-04-12'),
                'address' => self::v('نهج المثال تونس', 0.6), 'cinDate' => self::v('2020-01-15'), 'cinPlace' => self::v('تونس'),
                'nationality' => self::v('تونسية'),
            ])]],
        ])));

        // Sans l'accord du salarié, rien n'est envoyé
        $refused = $this->upload('/api/payroll/'.$karim.'/contract/id-card', 2);
        self::assertResponseStatusCodeSame(422);
        self::assertStringContainsString('accord du salarié', json_encode($refused, \JSON_UNESCAPED_UNICODE));

        $read = $this->upload('/api/payroll/'.$karim.'/contract/id-card', 2, ['consent' => '1']);

        self::assertResponseIsSuccessful();
        self::assertSame(['كريم بن صالح المثال', '1999-04-12', '2020-01-15', 'تونس'], [$read['fields']['name'], $read['fields']['birthDate'], $read['fields']['cinDate'], $read['fields']['cinPlace']]);
        // Numéro incomplet et adresse floue : signalés à vérifier
        self::assertSame(['cin', 'address'], $read['uncertain']);

        $this->upload('/api/payroll/'.$karim.'/contract/id-card', 3, ['consent' => '1']);
        self::assertResponseStatusCodeSame(422);
    }

    public function testIdCardReadingWithoutServiceAsksToFillByHand(): void
    {
        $this->loginAs($this->createCafe());
        $karim = $this->api('POST', '/api/employees', ['name' => 'Karim'])['id'];

        $read = $this->upload('/api/payroll/'.$karim.'/contract/id-card', 1, ['consent' => '1']);

        self::assertResponseStatusCodeSame(422);
        self::assertStringContainsString('à la main', json_encode($read, \JSON_UNESCAPED_UNICODE));
    }
}
