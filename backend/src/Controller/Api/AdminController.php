<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\Cafe;
use App\Entity\SubscriptionRequest;
use App\Entity\User;
use App\Enum\AccountRole;
use App\Enum\BusinessType;
use App\Enum\Feature;
use App\Exception\BusinessRuleException;
use App\Service\Billing\Subscriptions;
use Doctrine\ORM\EntityManagerInterface;
use Symfony\Bundle\FrameworkBundle\Controller\AbstractController;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\HttpKernel\Exception\NotFoundHttpException;
use Symfony\Component\PasswordHasher\Hasher\UserPasswordHasherInterface;
use Symfony\Component\Routing\Attribute\Route;

/**
 * Back-office de l'éditeur (ROLE_ADMIN, voir security.yaml) : la liste des établissements
 * et, pour chacun, les fonctionnalités ouvertes.
 */
#[Route('/api/admin')]
final class AdminController extends AbstractController
{
    public function __construct(private readonly EntityManagerInterface $em, private readonly Subscriptions $subscriptions)
    {
    }

    /** { features: [{key, label, description}], cafes: [{id, name, businessType, owner, accounts, createdAt, features: {key: bool}}] } */
    #[Route('/cafes', methods: ['GET'])]
    public function cafes(\App\Service\Room\FloorPlanReading $plans): JsonResponse
    {
        $accounts = [];
        $owners = [];
        foreach ($this->em->getRepository(User::class)->findAll() as $user) {
            $id = $user->getCafe()?->getId();
            if (null === $id) {
                continue;
            }
            $accounts[$id] = ($accounts[$id] ?? 0) + 1;
            if (AccountRole::Owner === $user->getRole()) {
                $owners[$id] ??= $user->getUserIdentifier();
            }
        }
        $cafes = $this->em->getRepository(Cafe::class)->findBy([], ['createdAt' => 'DESC']);

        return $this->json([
            'features' => array_map(static fn (Feature $f) => ['key' => $f->value, 'label' => $f->label(), 'description' => $f->description(),
                // Activités où la fonction existe : l'éditeur ne peut pas l'ouvrir ailleurs
                'activities' => array_values(array_map(static fn (BusinessType $t) => $t->value, array_filter(BusinessType::cases(), $f->existsFor(...))))], Feature::cases()),
            'plans' => array_map(Subscriptions::planJson(...), $this->subscriptions->plans()),
            'businessTypes' => array_map(static fn (BusinessType $t) => ['value' => $t->value, 'label' => $t->label()], BusinessType::cases()),
            'pendingRequests' => $this->em->getRepository(SubscriptionRequest::class)->count(['status' => 'pending']),
            'paymentInstructions' => $this->subscriptions->paymentInstructions(),
            'floorPlanReading' => ['on' => $plans->isOn(), 'connected' => $plans->isConnected()],
            'cafes' => array_map(fn (Cafe $c) => $this->cafe($c, $owners, $accounts), $cafes),
        ]);
    }

    /**
     * { features?: {key: bool}, plan?: « pro » | null, planEndsOn?: AAAA-MM-JJ } : ouvre ou ferme des fonctionnalités
     * d'un établissement, change sa formule ou sa date de fin (geste commercial, prolongation d'essai…).
     */
    #[Route('/cafes/{id}', requirements: ['id' => '\d+'], methods: ['PATCH'])]
    public function update(int $id, Request $request): JsonResponse
    {
        $cafe = $this->em->find(Cafe::class, $id) ?? throw new NotFoundHttpException();
        $in = Payload::fromRequest($request);
        if ($in->has('plan') || $in->has('planEndsOn')) {
            $code = $in->has('plan') ? $in->string('plan', null, 20) : $cafe->getPlan()?->getCode();
            $plan = null === $code || '' === $code ? null : $this->subscriptions->plan($code);
            $endsOn = $in->has('planEndsOn') ? $in->date('planEndsOn') : $cafe->getPlanEndsOn();
            if (null !== $plan && null === $endsOn) {
                throw new BusinessRuleException(['Indiquez la date de fin de la formule.']);
            }
            // Formule choisie par l'éditeur : ce n'est plus un essai, sauf simple prolongation de l'essai
            $trial = $cafe->isPlanTrial() && $plan === $cafe->getPlan();
            $cafe->setPlan($plan, $endsOn, $trial);
        }
        // Formule prévue ensuite (payée pendant l'essai…) : l'éditeur peut l'annuler, par exemple après un remboursement
        if ($in->has('nextPlan') && null === $in->string('nextPlan')) {
            $cafe->setNextPlan(null);
        }
        $features = $in->has('features') ? $in->map('features') : [];
        foreach ($features as $key => $open) {
            $feature = Feature::tryFrom((string) $key) ?? throw new BusinessRuleException([sprintf('Fonctionnalité inconnue : %s.', $key)]);
            if (!\is_bool($open)) {
                throw new BusinessRuleException(['Indiquez true ou false pour chaque fonctionnalité.']);
            }
            if (!$feature->existsFor($cafe->getBusinessType())) {
                throw new BusinessRuleException([sprintf('« %s » n\'existe pas pour l\'activité « %s ». Changez d\'abord l\'activité de l\'établissement.', $feature->label(), $cafe->getBusinessType()->label())]);
            }
            $cafe->setFeature($feature, $open);
        }
        $this->em->flush();

        return $this->json(['features' => $cafe->getFeatures(), 'subscription' => $this->subscriptions->status($cafe)]);
    }

    /** ?to=tearoom : ce qu'un changement d'activité ouvre, ferme et change au prix, avant de le confirmer. */
    #[Route('/cafes/{id}/activity', requirements: ['id' => '\d+'], methods: ['GET'])]
    public function previewActivity(int $id, Request $request): JsonResponse
    {
        $cafe = $this->em->find(Cafe::class, $id) ?? throw new NotFoundHttpException();

        return $this->json($this->activityChange($cafe, self::activity((string) $request->query->get('to'))));
    }

    /**
     * { businessType, from, confirmed: true } : change l'activité. Ni les articles, ni les ventes, ni la formule
     * et la période déjà payées ne changent ; le nouveau prix vaut à partir du prochain paiement.
     */
    #[Route('/cafes/{id}/activity', requirements: ['id' => '\d+'], methods: ['PUT'])]
    public function changeActivity(int $id, Request $request): JsonResponse
    {
        $cafe = $this->em->find(Cafe::class, $id) ?? throw new NotFoundHttpException();
        $in = Payload::fromRequest($request);
        $to = self::activity((string) $in->string('businessType', '', 20));
        if (true !== $in->bool('confirmed', false)) {
            throw new BusinessRuleException(['Confirmez le changement d\'activité.']);
        }
        if ($in->string('from', '', 20) !== $cafe->getBusinessType()->value) {
            throw new BusinessRuleException(['L\'activité a changé entre-temps : actualisez la page.']);
        }
        $change = $this->activityChange($cafe, $to);
        $cafe->setBusinessType($to);
        $this->em->flush();

        return $this->json($change + ['cafe' => [
            'businessType' => $to->value, 'businessTypeLabel' => $to->label(), 'features' => $cafe->getFeatures(), 'subscription' => $this->subscriptions->status($cafe),
        ]]);
    }

    private static function activity(string $value): BusinessType
    {
        return BusinessType::tryFrom($value) ?? throw new BusinessRuleException(['Activité inconnue.']);
    }

    /** @return array<string, mixed> */
    private function activityChange(Cafe $cafe, BusinessType $to): array
    {
        $from = $cafe->getBusinessType();
        $after = (clone $cafe)->setBusinessType($to);
        $names = static fn (Cafe $has, Cafe $hasNot, BusinessType $type) => array_values(array_map(static fn (Feature $f) => $f->label($type),
            array_filter(Feature::cases(), static fn (Feature $f) => $has->hasFeature($f) && !$hasNot->hasFeature($f))));
        $plan = $cafe->getPlan();
        $price = static fn (BusinessType $type) => null === $plan ? null : ['month' => $plan->price('month', $type), 'year' => $plan->price('year', $type)];

        return [
            'from' => $from->value, 'to' => $to->value, 'fromLabel' => $from->label(), 'toLabel' => $to->label(),
            'opens' => $names($after, $cafe, $to), 'closes' => $names($cafe, $after, $from),
            'planName' => $plan?->getName(), 'priceBefore' => $price($from), 'priceAfter' => $price($to),
            // La formule en cours reste jusqu'à sa fin, même si l'activité ne peut plus la choisir ensuite
            'planOffered' => null === $plan || $plan->isOfferedTo($to), 'planEndsOn' => $cafe->getPlanEndsOn()?->format('Y-m-d'),
            'upcomingReservations' => $this->em->createQuery('SELECT COUNT(r.id) FROM App\Entity\Reservation r WHERE r.cafe = :cafe AND r.startsAt > :now AND r.status IN (:open)')
                ->setParameters(['cafe' => $cafe, 'now' => \App\Service\Reservations\Reservations::now(), 'open' => [\App\Entity\Reservation::PENDING, \App\Entity\Reservation::CONFIRMED]])->getSingleScalarResult(),
        ];
    }

    /**
     * Aide client : le propriétaire a oublié son mot de passe. Un mot de passe provisoire est créé,
     * à lui dicter au téléphone ; il en choisira un autre à la connexion. Ses appareils sont déconnectés.
     */
    #[Route('/cafes/{id}/owner-password', requirements: ['id' => '\d+'], methods: ['POST'])]
    public function resetOwnerPassword(int $id, UserPasswordHasherInterface $hasher): JsonResponse
    {
        $cafe = $this->em->find(Cafe::class, $id) ?? throw new NotFoundHttpException();
        $owner = null;
        foreach ($this->em->getRepository(User::class)->findBy(['cafe' => $cafe], ['id' => 'ASC']) as $user) {
            if (AccountRole::Owner === $user->getRole()) {
                $owner = $user;
                break;
            }
        }
        if (null === $owner) {
            throw new BusinessRuleException(['Cet établissement n\'a pas de compte propriétaire.']);
        }
        $password = AccountsController::temporaryPassword();
        $owner->setPassword($hasher->hashPassword($owner, $password))->setMustChangePassword(true)->disableTwoFactor();
        $this->em->createQuery('DELETE FROM App\Entity\ApiToken t WHERE t.user = :user')->setParameter('user', $owner)->execute();
        $this->em->flush();

        return $this->json(['email' => $owner->getUserIdentifier(), 'temporaryPassword' => $password]);
    }

    /** Demandes d'abonnement : ?status=pending pour celles à traiter (les 200 plus récentes). */
    #[Route('/requests', methods: ['GET'])]
    public function requests(Request $request): JsonResponse
    {
        $status = $request->query->get('status');
        $criteria = \is_string($status) && '' !== $status ? ['status' => $status] : [];

        return $this->json(array_map(Subscriptions::requestJson(...),
            $this->em->getRepository(SubscriptionRequest::class)->findBy($criteria, ['createdAt' => 'DESC', 'id' => 'DESC'], 200)));
    }

    /** Paiement reçu : la formule est activée pour la durée payée. */
    #[Route('/requests/{id}/confirm', requirements: ['id' => '\d+'], methods: ['POST'])]
    public function confirm(int $id): JsonResponse
    {
        $demand = $this->pending($id);
        $this->em->wrapInTransaction(function () use ($demand): void {
            // Écriture conditionnelle d'abord : un double clic ne prolonge qu'une fois
            $this->subscriptions->decide($demand, 'confirmed');
            $this->subscriptions->grant($demand->getCafe(), $demand->getPlan(), $demand->getPeriod());
            $this->em->flush();
        });

        return $this->json(Subscriptions::requestJson($demand) + ['subscription' => $this->subscriptions->status($demand->getCafe())]);
    }

    /** { note? } : paiement non reçu ou demande erronée ; le motif est montré au propriétaire. */
    #[Route('/requests/{id}/reject', requirements: ['id' => '\d+'], methods: ['POST'])]
    public function reject(int $id, Request $request): JsonResponse
    {
        $demand = $this->pending($id);
        $this->subscriptions->decide($demand, 'rejected', Payload::fromRequest($request)->string('note', null, 200) ?: null);

        return $this->json(Subscriptions::requestJson($demand));
    }

    /**
     * { name, tagline, monthlyPrice, yearlyPrice, features: [clés], photosPerMonth?: int | null, ticketsPerMonth?: int | null,
     *   extraFeatures?, withoutFeatures?: { activité: [clés] } (en plus, ou absentes, pour cette activité),
     *   activityPrices?: { activité: { offered, monthlyPrice?, yearlyPrice? } } } : modifie une formule (prix en millimes).
     * Une activité absente d'activityPrices ne change pas ; un prix vide veut dire « le prix général ».
     */
    #[Route('/plans/{code}', methods: ['PUT'])]
    public function plan(string $code, Request $request): JsonResponse
    {
        $plan = $this->subscriptions->plan($code);
        $in = Payload::fromRequest($request);
        $plan->update($in->requiredString('name', 40), (string) $in->string('tagline', '', 160), (int) $in->positiveInt('monthlyPrice'), (int) $in->positiveInt('yearlyPrice'));
        if ($in->has('features')) {
            $plan->setFeatures(self::features($in->strings('features')));
        }
        foreach ($in->has('extraFeatures') ? $in->map('extraFeatures') : [] as $key => $keys) {
            $type = BusinessType::tryFrom((string) $key) ?? throw new BusinessRuleException([sprintf('Activité inconnue : %s.', $key)]);
            $extra = self::features(Payload::fromArray(['keys' => $keys])->strings('keys'));
            foreach ($extra as $feature) {
                if (!$feature->existsFor($type)) {
                    throw new BusinessRuleException([sprintf('« %s » n\'existe pas pour l\'activité « %s ».', $feature->label(), $type->label())]);
                }
            }
            $plan->setExtraFeatures($type, $extra);
        }
        foreach ($in->has('withoutFeatures') ? $in->map('withoutFeatures') : [] as $key => $keys) {
            $type = BusinessType::tryFrom((string) $key) ?? throw new BusinessRuleException([sprintf('Activité inconnue : %s.', $key)]);
            $plan->setWithoutFeatures($type, self::features(Payload::fromArray(['keys' => $keys])->strings('keys')));
        }
        if ($in->has('photosPerMonth')) {
            $plan->setPhotosPerMonth($in->positiveInt('photosPerMonth'));
        }
        if ($in->has('ticketsPerMonth')) {
            $plan->setTicketsPerMonth($in->positiveInt('ticketsPerMonth'));
        }
        foreach ($in->has('activityPrices') ? $in->map('activityPrices') : [] as $key => $price) {
            $type = BusinessType::tryFrom((string) $key) ?? throw new BusinessRuleException([sprintf('Activité inconnue : %s.', $key)]);
            if (!\is_array($price)) {
                throw new BusinessRuleException([sprintf('Prix illisible pour l\'activité « %s ».', $type->label())]);
            }
            $own = Payload::fromArray($price);
            $plan->setActivityPrice($type, $own->bool('offered', true) ?? true, $own->positiveInt('monthlyPrice'), $own->positiveInt('yearlyPrice'));
        }
        $this->em->flush();

        return $this->json(Subscriptions::planJson($plan));
    }

    /** { floorPlanReading } : lecture des plans de salle en photo, ouverte ou fermée pour tous. { paymentInstructions } : coordonnées de paiement montrées aux propriétaires (RIB, numéro D17…). */
    #[Route('/settings', methods: ['PUT'])]
    public function settings(Request $request, \App\Service\Room\FloorPlanReading $plans): JsonResponse
    {
        $in = Payload::fromRequest($request);
        if ($in->has('paymentInstructions')) {
            $this->subscriptions->setPaymentInstructions((string) $in->string('paymentInstructions', '', 2000));
        }
        if ($in->has('floorPlanReading')) {
            $plans->turn((bool) $in->bool('floorPlanReading'));
        }
        $this->em->flush();

        return $this->json(['paymentInstructions' => $this->subscriptions->paymentInstructions(), 'floorPlanReading' => ['on' => $plans->isOn(), 'connected' => $plans->isConnected()]]);
    }

    /** @param list<string> $keys @return list<Feature> */
    private static function features(array $keys): array
    {
        return array_map(static fn (string $k) => Feature::tryFrom($k) ?? throw new BusinessRuleException([sprintf('Fonctionnalité inconnue : %s.', $k)]), $keys);
    }

    private function pending(int $id): SubscriptionRequest
    {
        $demand = $this->em->find(SubscriptionRequest::class, $id) ?? throw new NotFoundHttpException();
        if (!$demand->isPending()) {
            throw new BusinessRuleException(['Cette demande est déjà traitée.']);
        }

        return $demand;
    }

    private function cafe(Cafe $c, array $owners, array $accounts): array
    {
        return [
            'id' => $c->getId(),
            'name' => $c->getName(),
            'businessType' => $c->getBusinessType()->value,
            'businessTypeLabel' => $c->getBusinessType()->label(),
            'owner' => $owners[$c->getId()] ?? null,
            'accounts' => $accounts[$c->getId()] ?? 0,
            'createdAt' => $c->getCreatedAt()->format('Y-m-d'),
            'features' => $c->getFeatures(),
            'closedFeatures' => array_values(array_filter(array_map(static fn (Feature $f) => $c->isClosedByEditor($f) ? $f->value : null, Feature::cases()))),
            'subscription' => $this->subscriptions->status($c),
        ];
    }
}
