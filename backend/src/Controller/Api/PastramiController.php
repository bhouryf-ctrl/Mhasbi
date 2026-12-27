<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\PastramiMessage;
use App\Entity\PastramiQuestion;
use App\Entity\User;
use App\Enum\AccountRole;
use App\Service\Pastrami\LocalGuide;
use App\Service\Pastrami\Pastrami;
use App\Service\Pastrami\PlatformMap;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Response;
use Symfony\Component\RateLimiter\RateLimiterFactory;
use Symfony\Component\Routing\Attribute\Route;

/**
 * Pastrami, le guide de l'application : état, conversation, visites guidées, questions sans réponse.
 * Disponible dans toutes les formules et pour tous les rôles (il respecte ce que chaque compte peut voir).
 */
#[Route('/api/pastrami')]
final class PastramiController extends ApiController
{
    /** État : en service ou non, messages restants aujourd'hui, historique, visites, écrans connus. */
    #[Route('', methods: ['GET'])]
    public function status(Pastrami $pastrami, PlatformMap $map): JsonResponse
    {
        $user = $this->user();
        $cafe = $this->cafe();

        return $this->json([
            'enabled' => $pastrami->enabled(),
            'remaining' => $pastrami->remaining($cafe),
            'history' => array_map(self::message(...), $pastrami->conversation($user)),
            'briefing' => ['enabled' => $user->isBriefingEnabled(), 'from' => $user->getBriefingFrom()],
            'welcome' => LocalGuide::welcome('fr'),
            'welcomeAr' => LocalGuide::welcome('ar'),
            'welcomeArb' => LocalGuide::welcome('arb'),
            'tours' => $map->toursForUser($user, $cafe),
            'screens' => array_map(static fn ($s) => ['id' => $s['id'], 'name' => $s['name'], 'locked' => $s['locked'], 'tour' => self::tourOf($s['id'], $map->toursForUser($user, $cafe))], $map->forUser($user, $cafe)),
        ]);
    }

    /** Un message : { message, screen?, lang? } → { text, actions, local, remaining }. */
    #[Route('/chat', methods: ['POST'])]
    public function chat(\Symfony\Component\HttpFoundation\Request $request, Pastrami $pastrami, RateLimiterFactory $pastramiLimiter): JsonResponse
    {
        $user = $this->user();
        $cafe = $this->cafe();
        // Pas plus de quelques messages par minute et par compte, en plus du quota du jour
        if (!$pastramiLimiter->create('pastrami-'.$user->getId())->consume()->isAccepted()) {
            return $this->json(['errors' => ['Doucement ! Attends quelques secondes avant le prochain message.']], Response::HTTP_TOO_MANY_REQUESTS);
        }
        $payload = Payload::fromRequest($request);
        $message = $payload->requiredString('message', 1000);
        $lang = $payload->string('lang', 'fr', 3);
        $reply = $pastrami->chat($user, $cafe, $message, $payload->string('screen', null, 40), \in_array($lang, ['ar', 'arb'], true) ? $lang : 'fr');

        return $this->json($reply + ['remaining' => $pastrami->remaining($cafe)]);
    }

    /**
     * Briefing du matin : renvoyé une seule fois par jour (puis gardé dans la conversation) ;
     * ?preview=1 le calcule sans l'enregistrer (réglages).
     */
    #[Route('/briefing', methods: ['GET'])]
    public function briefing(\Symfony\Component\HttpFoundation\Request $request, \App\Service\Pastrami\Briefing $briefing): JsonResponse
    {
        $now = new \DateTimeImmutable('now', new \DateTimeZone('Africa/Tunis'));
        if ($request->query->getBoolean('preview')) {
            $b = $briefing->build($this->user(), $this->cafe(), $now->setTime(0, 0));

            return $this->json(['briefing' => $b]);
        }

        return $this->json(['briefing' => $briefing->due($this->user(), $this->cafe(), $now)]);
    }

    /** Réglage du briefing, pour ce compte : { enabled?, from? (heure 0-23) } */
    #[Route('/briefing', methods: ['PUT'])]
    public function briefingSettings(\Symfony\Component\HttpFoundation\Request $request): JsonResponse
    {
        $user = $this->user();
        $in = Payload::fromRequest($request);
        if ($in->has('enabled')) {
            $user->setBriefingEnabled((bool) $in->bool('enabled'));
        }
        if ($in->has('from')) {
            $user->setBriefingFrom((int) $in->int('from', 0));
        }
        $this->em->flush();

        return $this->json(['enabled' => $user->isBriefingEnabled(), 'from' => $user->getBriefingFrom()]);
    }

    /** Effacer la conversation (de ce compte seulement). */
    #[Route('/history', methods: ['DELETE'])]
    public function clear(Pastrami $pastrami): JsonResponse
    {
        $pastrami->clear($this->user());

        return new JsonResponse(null, Response::HTTP_NO_CONTENT);
    }

    /** Questions sans réponse (propriétaire) : pour compléter la carte de l'application. */
    #[Route('/questions', methods: ['GET'])]
    public function questions(): JsonResponse
    {
        if (AccountRole::Owner !== $this->user()->getRole()) {
            throw $this->createAccessDeniedException();
        }
        $rows = $this->em->getRepository(PastramiQuestion::class)->findBy(['cafe' => $this->cafe()], ['id' => 'DESC'], 100);

        return $this->json(array_map(static fn (PastramiQuestion $q) => ['question' => $q->getQuestion(), 'screen' => $q->getScreen(), 'at' => $q->getCreatedAt()->format(\DATE_ATOM)], $rows));
    }

    private static function message(PastramiMessage $m): array
    {
        return ['role' => $m->getRole(), 'text' => $m->getContent(), 'actions' => $m->getActions(), 'at' => $m->getCreatedAt()->format(\DATE_ATOM)];
    }

    private static function tourOf(string $screen, array $tours): ?string
    {
        foreach ($tours as $t) {
            if (($t['steps'][0]['screen'] ?? null) === $screen) {
                return $t['id'];
            }
        }

        return null;
    }

    private function user(): User
    {
        $user = $this->getUser();
        \assert($user instanceof User);

        return $user;
    }
}
