<?php

namespace App\Tests\Functional;

use Anthropic\Client;
use App\Entity\PastramiMessage;
use App\Entity\User;
use App\Enum\AccountRole;
use App\Service\Pastrami\ClaudePastramiModel;
use App\Service\Pastrami\PastramiModel;
use App\Service\Pastrami\PastramiModelFactory;
use Doctrine\ORM\EntityManagerInterface;
use GuzzleHttp\Psr7\Response;
use Psr\Http\Client\ClientInterface;
use Psr\Http\Message\RequestInterface;
use Psr\Http\Message\ResponseInterface;
use Symfony\Component\PasswordHasher\Hasher\UserPasswordHasherInterface;

/** Pastrami, le guide : mode hors service, rôles, formules, outils (faux service Claude, aucun appel réel), quota. */
final class PastramiTest extends ApiTestCase
{
    /** @var list<array<string, mixed>> corps des requêtes envoyées au faux service Claude */
    private array $sent = [];

    /** Branche un faux service Claude qui répond, dans l'ordre, avec ces messages. */
    private function useModel(array ...$replies): void
    {
        $responses = array_map(static fn (array $r) => new Response(200, ['content-type' => 'application/json'], json_encode($r + [
            'id' => 'msg_'.bin2hex(random_bytes(3)), 'type' => 'message', 'role' => 'assistant', 'model' => 'claude-haiku-5-5',
            'stop_sequence' => null, 'usage' => ['input_tokens' => 1, 'output_tokens' => 1],
        ])), $replies);
        $sent = &$this->sent;
        $transport = new class($responses, $sent) implements ClientInterface {
            public function __construct(private array $responses, private array &$sent)
            {
            }

            public function sendRequest(RequestInterface $request): ResponseInterface
            {
                $this->sent[] = json_decode((string) $request->getBody(), true);

                return array_shift($this->responses) ?? throw new \RuntimeException('plus de réponse prévue');
            }
        };
        $this->client->disableReboot();
        static::getContainer()->set(PastramiModelFactory::class, new class($transport) extends PastramiModelFactory {
            public function __construct(private ClientInterface $transport)
            {
                parent::__construct('cle-de-test');
            }

            public function create(): ?PastramiModel
            {
                return new ClaudePastramiModel(new Client(apiKey: 'cle-de-test', requestOptions: ['transporter' => $this->transport, 'maxRetries' => 0]));
            }
        });
    }

    private function member(User $owner, AccountRole $role, string $email): User
    {
        $container = static::getContainer();
        $user = new User($email, $owner->getCafe(), $role);
        $user->setPassword($container->get(UserPasswordHasherInterface::class)->hashPassword($user, self::PASSWORD));
        $em = $container->get(EntityManagerInterface::class);
        $em->persist($user);
        $em->flush();

        return $user;
    }

    public function testWithoutKeyPastramiIsOutOfServiceButStillPointsToTheRightScreen(): void
    {
        $this->loginAs($this->createCafe());
        $status = $this->api('GET', '/api/pastrami');
        self::assertFalse($status['enabled']);
        self::assertStringContainsString('Ana Pastrami', $status['welcome']['text']);
        self::assertSame([], $status['history']);

        $reply = $this->api('POST', '/api/pastrami/chat', ['message' => 'win nzid facture ?', 'screen' => 'home']);
        self::assertTrue($reply['local']);
        self::assertStringContainsString('Pastrami yer9od chwaya', $reply['text']);
        self::assertSame(['type' => 'open', 'screen' => 'delivery', 'label' => 'Wassalni lghadi'], $reply['actions'][0]);
        // Les réponses de la carte ne consomment pas le quota du jour
        self::assertSame(50, $reply['remaining']);

        $history = $this->api('GET', '/api/pastrami')['history'];
        self::assertSame(['user', 'assistant'], array_column($history, 'role'));
        $this->api('DELETE', '/api/pastrami/history');
        self::assertResponseStatusCodeSame(204);
        self::assertSame([], $this->api('GET', '/api/pastrami')['history']);
    }

    public function testOutOfServiceFallbackStaysInDerjaEvenForAFrenchQuestion(): void
    {
        $this->loginAs($this->createCafe());
        $reply = $this->api('POST', '/api/pastrami/chat', ['message' => 'Comment je fais pour voir le stock ?']);
        self::assertTrue($reply['local']);
        self::assertStringStartsWith('Pastrami yer9od chwaya… 3awed ba3d chwaya', $reply['text']);
        self::assertStringNotContainsString('sieste', $reply['text']);
        $reply = $this->api('POST', '/api/pastrami/chat', ['message' => 'وين نشوف الستوك؟']);
        self::assertStringStartsWith('Pastrami يرقد شوية', $reply['text']);
    }

    public function testANewConversationNeverStartsWithAnAnswerWithoutItsQuestion(): void
    {
        $owner = $this->createCafe();
        $this->loginAs($owner);
        $em = static::getContainer()->get(EntityManagerInterface::class);
        $user = $em->getRepository(User::class)->find($owner->getId());
        $at = new \ReflectionProperty(PastramiMessage::class, 'createdAt');
        // Hier : une question et sa réponse sur le planning ; aujourd'hui : une réponse orpheline puis un vrai échange
        foreach ([
            [PastramiMessage::USER, 'win el planning ?', '-1 day'],
            [PastramiMessage::ASSISTANT, 'Hedhi fi « Planning ».', '-1 day'],
            [PastramiMessage::ASSISTANT, 'Réponse orpheline sur le planning', 'now'],
            [PastramiMessage::USER, 'win el stock ?', 'now'],
            [PastramiMessage::ASSISTANT, 'Hedhi fi « Stock ».', 'now'],
        ] as [$role, $content, $when]) {
            $m = new PastramiMessage($user->getCafe(), $user, $role, $content);
            // Heure enregistrée comme dans l'appli (horloge du serveur), pas en heure de Tunis
            $at->setValue($m, new \DateTimeImmutable($when));
            $em->persist($m);
        }
        $em->flush();

        $history = $this->api('GET', '/api/pastrami')['history'];
        self::assertSame(['win el stock ?', 'Hedhi fi « Stock ».'], array_column($history, 'text'));
    }

    public function testFrequentQuickRepliesDoNotCallTheModel(): void
    {
        $this->loginAs($this->createCafe());
        $this->useModel();
        $reply = $this->api('POST', '/api/pastrami/chat', ['message' => 'Nfhem el app']);
        self::assertSame([true, 'tour', 'first_day'], [$reply['local'], $reply['actions'][0]['type'], $reply['actions'][0]['tour']]);
        $reply = $this->api('POST', '/api/pastrami/chat', ['message' => 'Nchouf el stock']);
        self::assertSame(['open', 'stock'], [$reply['actions'][0]['type'], $reply['actions'][0]['screen']]);
        self::assertSame([], $this->sent);
    }

    public function testModelGuidesWithReadOnlyToolsAndCannotInventScreens(): void
    {
        $this->loginAs($this->createCafe());
        $this->useModel(
            ['stop_reason' => 'tool_use', 'content' => [
                ['type' => 'text', 'text' => 'Behi, nwarrik.'],
                ['type' => 'tool_use', 'id' => 'toolu_1', 'name' => 'ouvrir_ecran', 'input' => ['id_ecran' => 'caisse_magique']],
                ['type' => 'tool_use', 'id' => 'toolu_2', 'name' => 'montrer_element', 'input' => ['id_ecran' => 'stock', 'guide_id' => 'stock.loss', 'texte' => 'Enzel hna.']],
                ['type' => 'tool_use', 'id' => 'toolu_3', 'name' => 'lire_indicateurs', 'input' => ['liste' => ['stock_bas', 'essai']]],
                ['type' => 'tool_use', 'id' => 'toolu_4', 'name' => 'proposer_reponses', 'input' => ['reponses' => ['Mrigel', 'Nkammlou']]],
            ]],
            ['stop_reason' => 'end_turn', 'content' => [['type' => 'text', 'text' => 'Fi « Stock et pertes », enzel 3la « Déclarer une perte ou une casse ».']]],
        );

        $reply = $this->api('POST', '/api/pastrami/chat', ['message' => 'tkassret kes, chnouwa na3mel ?', 'screen' => 'stock', 'lang' => 'fr']);
        self::assertResponseIsSuccessful();
        self::assertFalse($reply['local']);
        self::assertSame("Behi, nwarrik.\nFi « Stock et pertes », enzel 3la « Déclarer une perte ou une casse ».", $reply['text']);
        // L'écran inventé n'a donné aucun bouton ; le bouton réel, oui
        self::assertSame([
            ['type' => 'show', 'screen' => 'stock', 'guide_id' => 'stock.loss', 'text' => 'Enzel hna.', 'label' => 'Warrini win'],
            ['type' => 'replies', 'replies' => ['Mrigel', 'Nkammlou']],
        ], $reply['actions']);
        self::assertSame(49, $reply['remaining']);

        self::assertCount(2, $this->sent);
        [$first, $second] = $this->sent;
        self::assertSame(['claude-haiku-5-5', 'low', 'ephemeral'], [$first['model'], $first['output_config']['effort'], $first['system'][0]['cache_control']['type']]);
        self::assertStringContainsString('Tu es Pastrami', $first['system'][0]['text']);
        self::assertStringContainsString('Écran actuel : Stock et pertes', $first['system'][1]['text']);
        self::assertSame(['ouvrir_ecran', 'montrer_element', 'lancer_visite', 'lire_indicateurs', 'chercher_dans_app', 'proposer_reponses', 'noter_question_sans_reponse'], array_column($first['tools'], 'name'));
        self::assertArrayHasKey('input_schema', $first['tools'][0]);
        // Les résultats des outils repartent tous dans un seul message, l'écran inventé en erreur
        $results = end($second['messages'])['content'];
        self::assertSame(['toolu_1', 'toolu_2', 'toolu_3', 'toolu_4'], array_column($results, 'tool_use_id'));
        self::assertTrue($results[0]['is_error']);
        self::assertFalse($results[1]['is_error']);
        $indicators = json_decode($results[2]['content'], true);
        self::assertSame(0, $indicators['stock_bas']['nombre']);
        self::assertSame(['Premium', true, 30], [$indicators['essai']['formule'], $indicators['essai']['essai_gratuit'], $indicators['essai']['jours_restants']]);
        // Le tour de l'assistant est renvoyé tel quel avant les résultats
        self::assertSame('assistant', $second['messages'][\count($second['messages']) - 2]['role']);
    }

    public function testEmployeeSeesOnlyWhatTheirRoleAllows(): void
    {
        $owner = $this->createCafe();
        $employee = $this->member($owner, AccountRole::Employee, sprintf('employe-%s@example.test', bin2hex(random_bytes(3))));
        $this->loginAs($employee);
        $this->useModel(
            ['stop_reason' => 'tool_use', 'content' => [
                ['type' => 'tool_use', 'id' => 'toolu_1', 'name' => 'ouvrir_ecran', 'input' => ['id_ecran' => 'leak']],
                ['type' => 'tool_use', 'id' => 'toolu_2', 'name' => 'lire_indicateurs', 'input' => ['liste' => ['ventes_du_jour', 'anti_fuite_du_mois']]],
            ]],
            ['stop_reason' => 'end_turn', 'content' => [['type' => 'text', 'text' => 'Hedhi mouch fi l\'accès mta3ek.']]],
        );
        $ids = array_column($this->api('GET', '/api/pastrami')['screens'], 'id');
        foreach (['leak', 'payroll', 'summary', 'treasury', 'stock', 'subscription'] as $hidden) {
            self::assertNotContains($hidden, $ids, $hidden);
        }
        self::assertContains('delivery', $ids);

        $reply = $this->api('POST', '/api/pastrami/chat', ['message' => 'nheb nchouf el fuite']);
        self::assertSame([], $reply['actions']);
        $results = end($this->sent[1]['messages'])['content'];
        self::assertTrue($results[0]['is_error']);
        self::assertSame(['ventes_du_jour' => 'non disponible pour ce compte', 'anti_fuite_du_mois' => 'non disponible pour ce compte'], json_decode($results[1]['content'], true));
        self::assertStringContainsString('Rôle : employé', $this->sent[0]['system'][1]['text']);

        $this->api('GET', '/api/pastrami/questions');
        self::assertResponseStatusCodeSame(403);
    }

    public function testAFeatureOutsideThePlanIsShownLockedToTheOwnerOnly(): void
    {
        $owner = $this->createCafe();
        $em = static::getContainer()->get(EntityManagerInterface::class);
        $owner->getCafe()->setPlan($em->getRepository(\App\Entity\Plan::class)->findOneBy(['code' => 'essentiel']), new \DateTimeImmutable('+10 days'));
        $em->flush();
        $manager = $this->member($owner, AccountRole::Manager, sprintf('gerant-%s@example.test', bin2hex(random_bytes(3))));

        $this->loginAs($owner);
        $screens = array_column($this->api('GET', '/api/pastrami')['screens'], null, 'id');
        self::assertTrue($screens['leak']['locked']);
        self::assertFalse($screens['stock']['locked']);
        $reply = $this->api('POST', '/api/pastrami/chat', ['message' => 'chnouwa ma3neha fuite probable ?']);
        self::assertStringContainsString('mouch fi el formule', $reply['text']);
        self::assertSame('subscription', $reply['actions'][0]['screen']);

        $this->loginAs($manager);
        self::assertNotContains('leak', array_column($this->api('GET', '/api/pastrami')['screens'], 'id'));
    }

    public function testDailyQuotaFallsBackToTheMapAndUnansweredQuestionsAreKept(): void
    {
        $owner = $this->createCafe();
        $this->loginAs($owner);
        $this->useModel(
            ['stop_reason' => 'tool_use', 'content' => [['type' => 'tool_use', 'id' => 'toolu_1', 'name' => 'noter_question_sans_reponse', 'input' => ['question' => 'Comment imprimer le menu en A3 ?']]]],
            ['stop_reason' => 'end_turn', 'content' => [['type' => 'text', 'text' => 'Ma na3rafech belgdé, ama tnajjem tlawwej b Ctrl+K.']]],
        );
        $this->api('POST', '/api/pastrami/chat', ['message' => 'kifech nimprimi el menu A3 ?']);
        self::assertSame([['question' => 'Comment imprimer le menu en A3 ?', 'screen' => null]], array_map(static fn ($q) => ['question' => $q['question'], 'screen' => $q['screen']], $this->api('GET', '/api/pastrami/questions')));

        $em = static::getContainer()->get(EntityManagerInterface::class);
        $user = $em->getRepository(User::class)->find($owner->getId());
        for ($i = 0; $i < 49; ++$i) {
            $em->persist(new PastramiMessage($user->getCafe(), $user, PastramiMessage::ASSISTANT, 'réponse'));
        }
        $em->flush();
        $reply = $this->api('POST', '/api/pastrami/chat', ['message' => 'win nzid facture ?']);
        self::assertSame([true, 0], [$reply['local'], $reply['remaining']]);
        self::assertStringContainsString('El quota mta3 lyoum wfé', $reply['text']);
        self::assertCount(2, $this->sent);
    }
}
