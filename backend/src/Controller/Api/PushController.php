<?php

namespace App\Controller\Api;

use App\Entity\PushSubscription;
use App\Entity\User;
use App\Exception\BusinessRuleException;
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
    public function subscribe(Request $request): JsonResponse
    {
        $in = $request->toArray();
        $endpoint = \is_string($in['endpoint'] ?? null) ? $in['endpoint'] : '';
        $p256dh = \is_string($in['keys']['p256dh'] ?? null) ? $in['keys']['p256dh'] : '';
        $auth = \is_string($in['keys']['auth'] ?? null) ? $in['keys']['auth'] : '';
        if (\strlen($endpoint) > 2000 || !WebPush::allowedEndpoint($endpoint) || 65 !== \strlen(WebPush::unb64($p256dh)) || 16 !== \strlen(WebPush::unb64($auth))) {
            throw new BusinessRuleException(['Ce navigateur ne peut pas recevoir de notifications.']);
        }
        $user = $this->getUser();
        \assert($user instanceof User);
        $repository = $this->em->getRepository(PushSubscription::class);
        $existing = $repository->findOneBy(['endpoint' => $endpoint]);
        if (null !== $existing) {
            $existing->update($user, $p256dh, $auth);
        } else {
            $this->em->persist(new PushSubscription($user, $endpoint, $p256dh, $auth));
        }
        $this->em->flush();

        return $this->json(['subscribed' => true], 201);
    }

    /** { endpoint } : ne plus recevoir les notifications sur ce navigateur. */
    #[Route('', methods: ['DELETE'])]
    public function unsubscribe(Request $request): JsonResponse
    {
        $endpoint = $request->toArray()['endpoint'] ?? null;
        $subscription = \is_string($endpoint) ? $this->em->getRepository(PushSubscription::class)->findOneBy(['endpoint' => $endpoint, 'user' => $this->getUser()]) : null;
        if (null !== $subscription) {
            $this->em->remove($subscription);
            $this->em->flush();
        }

        return $this->json(['subscribed' => false]);
    }
}
