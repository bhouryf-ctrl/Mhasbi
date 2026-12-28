<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Service\Site\SiteAssistant;
use Symfony\Bundle\FrameworkBundle\Controller\AbstractController;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\HttpFoundation\Response;
use Symfony\Component\RateLimiter\RateLimiterFactory;
use Symfony\Component\Routing\Attribute\Route;

/** Assistant du site public (sans compte). */
final class SiteChatController extends AbstractController
{
    private const MAX_MESSAGES = 20;

    /** { messages: [{ role: user|assistant, content }] } → { text, link, local } */
    #[Route('/api/site-chat', methods: ['POST'])]
    public function chat(Request $request, SiteAssistant $assistant, RateLimiterFactory $siteChatLimiter): JsonResponse
    {
        if (!$siteChatLimiter->create($request->getClientIp() ?? 'inconnu')->consume()->isAccepted()) {
            return $this->json(['errors' => ['Trop de messages à la suite. Réessayez dans une minute.']], Response::HTTP_TOO_MANY_REQUESTS);
        }
        if (\strlen($request->getContent()) > 64_000) {
            return $this->invalid();
        }
        $messages = [];
        foreach (\array_slice(Payload::fromRequest($request)->list('messages'), -self::MAX_MESSAGES) as $row) {
            $role = $row->string('role', '');
            if (!\in_array($role, ['user', 'assistant'], true)) {
                return $this->invalid();
            }
            // Une réponse de l'assistant peut être plus longue qu'une question
            $content = $row->string('content', '', 'user' === $role ? SiteAssistant::MAX_LENGTH : 4000);
            if ('' !== $content) {
                $messages[] = ['role' => $role, 'content' => $content];
            }
        }
        if ([] === $messages || 'user' !== $messages[array_key_last($messages)]['role']) {
            return $this->invalid();
        }

        return $this->json($assistant->reply($messages));
    }

    private function invalid(): JsonResponse
    {
        return $this->json(['errors' => ['Écrivez votre question.']], Response::HTTP_UNPROCESSABLE_ENTITY);
    }
}
