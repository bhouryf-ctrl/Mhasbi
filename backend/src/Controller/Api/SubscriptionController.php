<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\Plan;
use App\Entity\SubscriptionRequest;
use App\Entity\User;
use App\Exception\BusinessRuleException;
use App\Service\Billing\PhotoAllowance;
use App\Service\Billing\Subscriptions;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\Routing\Attribute\Route;

/**
 * Abonnement de l'établissement, côté propriétaire (ROLE_OWNER, voir security.yaml) : formules,
 * demande d'abonnement avec le moyen de paiement choisi, suivi des demandes.
 */
#[Route('/api/subscription')]
final class SubscriptionController extends ApiController
{
    /** { current, plans (celles de l'activité, à son prix TTC), photos: { used, limit }, tickets: { used, limit, ownCount }, requests, paymentInstructions, methods } */
    #[Route('', methods: ['GET'])]
    public function show(Subscriptions $subscriptions, PhotoAllowance $photos): JsonResponse
    {
        $requests = $this->em->getRepository(SubscriptionRequest::class)->findBy(['cafe' => $this->cafe()], ['createdAt' => 'DESC', 'id' => 'DESC'], 20);

        return $this->json([
            'current' => $subscriptions->status($this->cafe()),
            'plans' => array_map(fn (Plan $p) => Subscriptions::planJsonFor($p, $this->cafe()), $subscriptions->plansFor($this->cafe())),
            'photos' => ['used' => $photos->used($this->cafe()), 'limit' => $photos->limit($this->cafe())],
            // ownCount : tickets comptés à part ; sinon ils font partie des photos
            'tickets' => ['used' => $photos->used($this->cafe(), true), 'limit' => $photos->limit($this->cafe(), true), 'ownCount' => $this->cafe()->hasFeature(\App\Enum\Feature::TicketReading) && PhotoAllowance::countsTickets($this->cafe())],
            'features' => array_map(fn (\App\Enum\Feature $f) => ['key' => $f->value, 'label' => $f->label($this->cafe()->getBusinessType()), 'description' => $f->description()], \App\Enum\Feature::forActivity($this->cafe()->getBusinessType())),
            'requests' => array_map(Subscriptions::requestJson(...), $requests),
            'paymentInstructions' => $subscriptions->paymentInstructions(),
            'methods' => array_map(static fn (string $k, string $label) => ['key' => $k, 'label' => $label], array_keys(SubscriptionRequest::METHODS), SubscriptionRequest::METHODS),
        ]);
    }

    /** { plan: « pro », period: « month » | « year », method: « transfer » | « d17 » | « cash », reference? } */
    #[Route('/requests', methods: ['POST'])]
    public function request(Request $request, Subscriptions $subscriptions): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $plan = $subscriptions->plan((string) $in->requiredString('plan', 20));
        if (!\in_array($plan, $subscriptions->plansFor($this->cafe()), true)) {
            throw new BusinessRuleException([sprintf('La formule %s n\'est pas proposée pour votre activité.', $plan->getName())]);
        }
        $period = (string) $in->requiredString('period', 10);
        if (!\in_array($period, SubscriptionRequest::PERIODS, true)) {
            throw new BusinessRuleException(['Durée : au mois ou à l\'année.']);
        }
        $method = (string) $in->requiredString('method', 10);
        if (!isset(SubscriptionRequest::METHODS[$method])) {
            throw new BusinessRuleException(['Moyen de paiement : virement, D17 ou espèces.']);
        }
        $pending = $this->em->getRepository(SubscriptionRequest::class)->findOneBy(['cafe' => $this->cafe(), 'status' => 'pending']);
        if (null !== $pending) {
            throw new BusinessRuleException(['Une demande est déjà en attente : annulez-la pour en faire une autre.']);
        }
        $user = $this->getUser();
        $demand = new SubscriptionRequest($this->cafe(), $plan, $period, $method, $in->string('reference', null, 200) ?: null,
            $user instanceof User ? $user->getUserIdentifier() : '');
        $this->em->persist($demand);
        try {
            $this->em->flush();
        } catch (\Doctrine\DBAL\Exception\UniqueConstraintViolationException) {
            throw new BusinessRuleException(['Une demande est déjà en attente : annulez-la pour en faire une autre.']);
        }

        return $this->json(Subscriptions::requestJson($demand), 201);
    }

    /** Annule une demande encore en attente. */
    #[Route('/requests/{id}', requirements: ['id' => '\d+'], methods: ['DELETE'])]
    public function cancel(int $id, Subscriptions $subscriptions): JsonResponse
    {
        $demand = $this->own(SubscriptionRequest::class, $id);
        $subscriptions->decide($demand, 'cancelled');

        return $this->json(Subscriptions::requestJson($demand));
    }
}
