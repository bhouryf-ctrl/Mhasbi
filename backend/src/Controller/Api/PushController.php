<?php

namespace App\Controller\Api;

use App\Entity\PushSubscription;
use App\Entity\User;
use App\Service\Push\WebPush;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\Routing\Attribute\Route;

/** Abonner ce navigateur aux notifications du compte connecté (demandes de l'équipe…). */
#[Route('/api/push')]
final class PushController extends ApiController
{
    #[Route('', methods: ['GET'])]
    public function key(WebPush $push): JsonResponse
    {
        return $this->json(['enabled' => $push->enabled(), 'publicKey' => $push->enabled() ? $push->publicKey() : null]);
    }

    /** { endpoint, keys: { p256dh, auth } } : l'objet que donne le navigateur. */
    #[Route('', methods: ['POST'])]
    public function subscribe(Request $request, WebPush $push): JsonResponse
    {
        $in = $request->toArray();
        $user = $this->getUser();
        \assert($user instanceof User);
        $push->subscribe($user, null, \is_string($in['endpoint'] ?? null) ? $in['endpoint'] : '',
            \is_string($in['keys']['p256dh'] ?? null) ? $in['keys']['p256dh'] : '', \is_string($in['keys']['auth'] ?? null) ? $in['keys']['auth'] : '');

        return $this->json(['subscribed' => true], 201);
    }

    /** { endpoint } : ne plus recevoir les notifications sur ce navigateur. */
    #[Route('', methods: ['DELETE'])]
    public function unsubscribe(Request $request): JsonResponse
    {
        $endpoint = $request->toArray()['endpoint'] ?? null;
        $subscription = \is_string($endpoint) ? $this->em->getRepository(PushSubscription::class)->findOneBy(['endpoint' => $endpoint, 'user' => $this->getUser() instanceof User ? $this->getUser()->getMain() : null, 'reservation' => null]) : null;
        if (null !== $subscription) {
            $this->em->remove($subscription);
            $this->em->flush();
        }

        return $this->json(['subscribed' => false]);
    }
}
