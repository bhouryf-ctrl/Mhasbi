<?php

namespace App\Service\Billing;

use App\Entity\Cafe;
use App\Entity\Plan;
use App\Entity\PlatformSetting;
use App\Entity\SubscriptionRequest;
use App\Enum\Feature;
use App\Exception\BusinessRuleException;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Abonnements : essai gratuit à la création, demandes du propriétaire, activation par l'éditeur
 * une fois le paiement reçu (virement, D17, espèces).
 */
final class Subscriptions
{
    public const TRIAL_DAYS = 30;

    public function __construct(private readonly EntityManagerInterface $em)
    {
    }

    /** @return list<Plan> */
    public function plans(): array
    {
        return $this->em->getRepository(Plan::class)->findBy([], ['position' => 'ASC']);
    }

    public function plan(string $code): Plan
    {
        return $this->em->getRepository(Plan::class)->findOneBy(['code' => $code])
            ?? throw new BusinessRuleException([sprintf('Formule inconnue : %s.', $code)]);
    }

    /** Essai gratuit de la formule la plus complète */
    public function startTrial(Cafe $cafe): void
    {
        $plans = $this->plans();
        if ([] !== $plans) {
            $cafe->setPlan(end($plans), new \DateTimeImmutable(sprintf('today +%d days', self::TRIAL_DAYS - 1)), trial: true);
        }
    }

    /**
     * Active une formule payée. Même formule encore en cours : la nouvelle période s'ajoute à la fin ;
     * sinon (essai, changement de formule, abonnement échu) elle commence aujourd'hui.
     */
    public function grant(Cafe $cafe, Plan $plan, string $period): \DateTimeImmutable
    {
        $today = new \DateTimeImmutable('today');
        $start = $cafe->getPlan() === $plan && !$cafe->isPlanTrial() && $cafe->isPlanActive($today) ? $cafe->getPlanEndsOn()->modify('+1 day') : $today;
        $endsOn = $start->modify('year' === $period ? '+1 year' : '+1 month')->modify('-1 day');
        $cafe->setPlan($plan, $endsOn);

        return $endsOn;
    }

    /** Formule la moins chère qui ouvre cette fonctionnalité */
    public function cheapestPlanFor(Feature $feature): ?Plan
    {
        foreach ($this->plans() as $plan) {
            if ($plan->includes($feature)) {
                return $plan;
            }
        }

        return null;
    }

    public function paymentInstructions(): string
    {
        return $this->em->find(PlatformSetting::class, PlatformSetting::PAYMENT_INSTRUCTIONS)?->getValue() ?? '';
    }

    public function setPaymentInstructions(string $text): void
    {
        $setting = $this->em->find(PlatformSetting::class, PlatformSetting::PAYMENT_INSTRUCTIONS);
        if (null === $setting) {
            $this->em->persist(new PlatformSetting(PlatformSetting::PAYMENT_INSTRUCTIONS, $text));
        } else {
            $setting->setValue($text);
        }
    }

    /** @return array<string, mixed> */
    public static function planJson(Plan $plan): array
    {
        return [
            'code' => $plan->getCode(),
            'name' => $plan->getName(),
            'tagline' => $plan->getTagline(),
            'monthlyPrice' => $plan->getMonthlyPrice(),
            'yearlyPrice' => $plan->getYearlyPrice(),
            'features' => $plan->getFeatures(),
        ];
    }

    /** @return array<string, mixed> état de l'abonnement d'un établissement */
    public function status(Cafe $cafe): array
    {
        $today = new \DateTimeImmutable('today');
        $active = $cafe->isPlanActive($today);
        $endsOn = $cafe->getPlanEndsOn();
        $pending = $this->em->getRepository(SubscriptionRequest::class)->findOneBy(['cafe' => $cafe, 'status' => 'pending']);

        return [
            'plan' => $cafe->getPlan()?->getCode(),
            'planName' => $cafe->getPlan()?->getName(),
            'trial' => $cafe->isPlanTrial(),
            'active' => $active,
            'endsOn' => $endsOn?->format('Y-m-d'),
            'daysLeft' => $active ? (int) $today->diff($endsOn)->days + 1 : 0,
            'pendingRequest' => null !== $pending,
        ];
    }

    /** @return array<string, mixed> */
    public static function requestJson(SubscriptionRequest $r): array
    {
        return [
            'id' => $r->getId(),
            'cafeId' => $r->getCafe()->getId(),
            'cafe' => $r->getCafe()->getName(),
            'plan' => $r->getPlan()->getCode(),
            'planName' => $r->getPlan()->getName(),
            'period' => $r->getPeriod(),
            'amount' => $r->getAmount(),
            'method' => $r->getMethod(),
            'methodLabel' => SubscriptionRequest::METHODS[$r->getMethod()] ?? $r->getMethod(),
            'reference' => $r->getReference(),
            'status' => $r->getStatus(),
            'requestedBy' => $r->getRequestedBy(),
            'createdAt' => $r->getCreatedAt()->format(\DATE_ATOM),
            'decidedAt' => $r->getDecidedAt()?->format(\DATE_ATOM),
            'note' => $r->getNote(),
        ];
    }
}
