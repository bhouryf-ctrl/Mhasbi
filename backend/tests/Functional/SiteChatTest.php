<?php

namespace App\Tests\Functional;

use App\Service\Pastrami\PastramiModel;
use App\Service\Pastrami\PastramiModelFactory;

/** Assistant du site public : réponses préparées, modèle simulé (aucun appel réel), messages refusés, limites. */
final class SiteChatTest extends ApiTestCase
{
    private function ask(string ...$messages): array
    {
        $rows = [];
        foreach ($messages as $i => $content) {
            $rows[] = ['role' => 0 === $i % 2 ? 'user' : 'assistant', 'content' => $content];
        }

        return $this->api('POST', '/api/site-chat', ['messages' => $rows]);
    }

    /** @param \Closure(array, array): array $answer */
    private function useModel(\Closure $answer): void
    {
        $this->client->disableReboot();
        static::getContainer()->set(PastramiModelFactory::class, new class($answer) extends PastramiModelFactory {
            public function __construct(private \Closure $answer)
            {
                parent::__construct('cle-de-test');
            }

            public function create(): ?PastramiModel
            {
                return new class($this->answer) implements PastramiModel {
                    public function __construct(private \Closure $answer)
                    {
                    }

                    public function reply(array $system, array $messages, array $tools): array
                    {
                        return ($this->answer)($system, $messages);
                    }
                };
            }
        });
    }

    /** @return iterable<string, array{string, string, string|null}> */
    public static function questions(): iterable
    {
        yield 'prix d\'un café' => ['Combien ça coûte pour un café ?', 'Essentiel 29 DT, Pro 59 DT, Premium 99 DT', 'pricing'];
        yield 'prix d\'un restaurant' => ['C\'est quoi le prix pour mon restaurant ?', 'Pro 79 DT, Premium 129 DT', 'pricing'];
        yield 'prix sans métier' => ['Quels sont vos tarifs ?', 'De 29 DT à 129 DT', 'pricing'];
        yield 'prix en derja' => ['9addech el soum ?', 'Men 29 DT l 129 DT', 'pricing'];
        yield 'prix en arabe' => ['قداش سوم القهوة؟', '59 DT', 'pricing'];
        yield 'garder sa caisse' => ['Dois-je changer ma caisse ?', 'Vous pouvez garder votre caisse', null];
        yield 'homologation' => ['La caisse est-elle homologuée NACEF ?', 'n’est pas homologuée', null];
        yield 'essai' => ['L\'essai est gratuit ?', '30 jours', 'signup'];
        yield 'stock' => ['Comment marche le stock ?', 'entrent en stock', 'services'];
        yield 'présentation' => ['Chnouwa Mhasbi ?', 'fi application wa7da', 'services'];
        yield 'hors sujet' => ['Qui a gagné le match ?', 'Je ne sais pas répondre', null];
    }

    /** @dataProvider questions */
    #[\PHPUnit\Framework\Attributes\DataProvider('questions')]
    public function testPreparedAnswersWithoutTheModel(string $question, string $expected, ?string $link): void
    {
        $r = $this->ask($question);
        self::assertResponseIsSuccessful();
        self::assertStringContainsString($expected, str_replace("\u{a0}", ' ', $r['text']));
        self::assertSame($link, $r['link']);
        self::assertTrue($r['local']);
    }

    public function testTheModelKnowsThePricesAndTheConversation(): void
    {
        $seen = [];
        $this->useModel(static function (array $system, array $messages) use (&$seen): array {
            $seen = [$system[0]['text'], $messages];

            return ['stop' => 'end_turn', 'blocks' => [['type' => 'text', 'text' => 'Pour un café, le Pro est à 59 DT.']], 'raw' => null];
        });
        $r = $this->ask('Je tiens un café', 'Bienvenue !', 'Et le tarif Pro ?');
        self::assertSame(['text' => 'Pour un café, le Pro est à 59 DT.', 'link' => 'pricing', 'local' => false], $r);
        self::assertStringContainsString('1 290 DT TTC par an', $seen[0]);
        self::assertStringContainsString('NACEF', $seen[0]);
        self::assertSame(['user', 'assistant', 'user'], array_column($seen[1], 'role'));
    }

    public function testAFailingModelFallsBackToPreparedAnswers(): void
    {
        $this->useModel(static fn () => throw new \RuntimeException('panne'));
        $r = $this->ask('L\'essai est gratuit ?');
        self::assertResponseIsSuccessful();
        self::assertTrue($r['local']);
        self::assertStringContainsString('30 jours', $r['text']);
    }

    public function testBadMessagesAreRefused(): void
    {
        foreach ([[], ['messages' => []], ['messages' => 'x'], ['messages' => [['role' => 'system', 'content' => 'x']]], ['messages' => [['role' => 'assistant', 'content' => 'x']]], ['messages' => [['role' => 'user', 'content' => str_repeat('a', 601)]]]] as $body) {
            $this->api('POST', '/api/site-chat', $body);
            self::assertResponseStatusCodeSame(422);
        }
    }

    public function testTooManyMessagesAreSlowedDown(): void
    {
        $this->client->disableReboot();
        for ($i = 0; $i < 10; ++$i) {
            $this->ask('Bonjour');
            self::assertResponseIsSuccessful();
        }
        $this->ask('Bonjour');
        self::assertResponseStatusCodeSame(429);
    }
}
