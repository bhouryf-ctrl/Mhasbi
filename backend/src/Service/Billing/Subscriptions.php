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

    /**
     * Formules proposées à un établissement : celles de son activité, plus celle qu'il paie déjà
     * (en cours ou prévue ensuite), pour qu'il puisse la renouveler même si elle n'est plus proposée.
     *
     * @return list<Plan>
     */
    public function plansFor(Cafe $cafe): array
    {
        $paid = [$cafe->isPlanActive() && !$cafe->isPlanTrial() ? $cafe->getPlan() : null, $cafe->getNextPlan()];

        return array_values(array_filter($this->plans(), static fn (Plan $p) => $p->isOfferedTo($cafe->getBusinessType()) || \in_array($p, $paid, true)));
    }

    public function plan(string $code): Plan
    {
        return $this->em->getRepository(Plan::class)->findOneBy(['code' => $code])
            ?? throw new BusinessRuleException([sprintf('Formule inconnue : %s.', $code)]);
    }

    /** Formule de l'essai gratuit : la plus complète parmi celles proposées à l'activité */
    public function trialPlan(\App\Enum\BusinessType $type): ?Plan
    {
        $plans = array_filter($this->plans(), static fn (Plan $p) => $p->isOfferedTo($type));

        return [] === $plans ? null : end($plans);
    }

    public function startTrial(Cafe $cafe): void
    {
        $plan = $this->trialPlan($cafe->getBusinessType());
        if (null !== $plan) {
            $cafe->setPlan($plan, new \DateTimeImmutable(sprintf('today +%d days', self::TRIAL_DAYS - 1)), trial: true);
        }
    }

    /**
     * Active une formule payée, sans faire perdre de jours au client :
     * - pendant l'essai, la formule payée commence le lendemain de la fin de l'essai ;
     * - même formule en cours : la période s'ajoute à la fin ;
     * - formule plus chère : elle commence aujourd'hui, et les jours restants de l'ancienne sont convertis
     *   au prorata du prix (ex. 10 jours à 29 DT = 4 jours à 59 DT) ;
     * - formule moins chère : elle prend le relais à la fin de la formule en cours ;
     * - sans formule active : elle commence aujourd'hui.
     *
     * @return array{0: \DateTimeImmutable, 1: \DateTimeImmutable} premier et dernier jour de la période payée
     */
    public function grant(Cafe $cafe, Plan $plan, string $period, ?\DateTimeImmutable $today = null): array
    {
        $today ??= new \DateTimeImmutable('today');
        $length = 'year' === $period ? '+1 year' : '+1 month';
        $current = $cafe->getPlan();
        $active = $cafe->isPlanActive($today);
        $next = $cafe->getNextPlan();

        // Une formule est déjà prévue ensuite : on ne peut que la prolonger
        if (null !== $next) {
            if ($next !== $plan) {
                throw new BusinessRuleException([sprintf('La formule %s est déjà prévue après la formule en cours : modifiez-la dans la fiche de l\'établissement avant d\'activer celle-ci.', $next->getName())]);
            }
            $start = $cafe->getNextPlanEndsOn()->modify('+1 day');
            $end = $start->modify($length)->modify('-1 day');
            $cafe->setNextPlan($plan, $cafe->getNextPlanStartsOn(), $end);

            return [$start, $end];
        }

        $type = $cafe->getBusinessType();
        $newPrice = $plan->price('month', $type);
        $oldPrice = $current?->price('month', $type) ?? 0;
        if ($active && ($cafe->isPlanTrial() || ($current !== $plan && $newPrice < $oldPrice))) {
            $start = $cafe->getPlanEndsOn()->modify('+1 day');
            $end = $start->modify($length)->modify('-1 day');
            $cafe->setNextPlan($plan, $start, $end);

            return [$start, $end];
        }

        if ($active && $current === $plan) {
            $start = $cafe->getPlanEndsOn()->modify('+1 day');
            $end = $start->modify($length)->modify('-1 day');
            $cafe->setPlan($plan, $end);

            return [$start, $end];
        }

        $end = $today->modify($length)->modify('-1 day');
        if ($active && $oldPrice > 0) {
            $left = (int) $today->diff($cafe->getPlanEndsOn())->days + 1;
            $credit = intdiv($left * $oldPrice, max(1, $newPrice));
            $end = $end->modify(sprintf('+%d days', $credit));
        }
        $cafe->setPlan($plan, $end);

        return [$today, $end];
    }

    /**
     * Décide une demande en attente (confirmée, refusée, annulée) en une seule écriture conditionnelle :
     * deux clics ou deux décisions simultanées ne peuvent pas la traiter deux fois.
     */
    public function decide(SubscriptionRequest $demand, string $status, ?string $note = null): void
    {
        $changed = $this->em->createQuery('UPDATE '.SubscriptionRequest::class.' r SET r.status = :status, r.note = :note, r.decidedAt = :now WHERE r.id = :id AND r.status = :pending')
            ->setParameters(['status' => $status, 'note' => $note, 'now' => new \DateTimeImmutable(), 'id' => $demand->getId(), 'pending' => 'pending'])
            ->execute();
        if (1 !== $changed) {
            throw new BusinessRuleException(['Cette demande est déjà traitée.']);
        }
        $this->em->refresh($demand);
    }

    /** Formule la moins chère, parmi celles proposées à l'établissement, qui ouvre cette fonctionnalité */
    public function cheapestPlanFor(Feature $feature, Cafe $cafe): ?Plan
    {
        foreach ($this->plansFor($cafe) as $plan) {
            if ($cafe->receives($plan, $feature)) {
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

    /** @return array<string, mixed> formule vue par l'éditeur : prix général et prix par activité */
    public static function planJson(Plan $plan): array
    {
        return [
            'code' => $plan->getCode(),
            'name' => $plan->getName(),
            'tagline' => $plan->getTagline(),
            'monthlyPrice' => $plan->getMonthlyPrice(),
            'yearlyPrice' => $plan->getYearlyPrice(),
            'activityPrices' => (object) $plan->getActivityPrices(),
            'photosPerMonth' => $plan->getPhotosPerMonth(),
            'ticketsPerMonth' => $plan->getTicketsPerMonth(),
            'features' => $plan->getFeatures(),
            'extraFeatures' => (object) $plan->getExtraFeatures(),
            'withoutFeatures' => (object) $plan->getWithoutFeatures(),
            // Ce que chaque activité reçoit vraiment, montré à l'éditeur
            'activityFeatures' => array_combine(array_column(\App\Enum\BusinessType::cases(), 'value'),
                array_map(static fn (\App\Enum\BusinessType $t) => self::featuresFor($plan, $t), \App\Enum\BusinessType::cases())),
        ];
    }

    /** @return array<string, mixed> formule vue par un établissement : le prix et les fonctions de son activité */
    public static function planJsonFor(Plan $plan, Cafe $cafe): array
    {
        $type = $cafe->getBusinessType();
        $json = ['monthlyPrice' => $plan->price('month', $type), 'yearlyPrice' => $plan->price('year', $type)] + self::planJson($plan);
        unset($json['activityPrices'], $json['extraFeatures'], $json['withoutFeatures'], $json['activityFeatures']);
        $json['features'] = array_values(array_map(static fn (Feature $f) => $f->value, array_filter(Feature::cases(), static fn (Feature $f) => $cafe->receives($plan, $f))));

        return $json;
    }

    /** @return list<string> ce que l'activité reçoit vraiment de cette formule */
    public static function featuresFor(Plan $plan, \App\Enum\BusinessType $type): array
    {
        return array_values(array_map(static fn (Feature $f) => $f->value, array_filter(Feature::forActivity($type), static fn (Feature $f) => $plan->includes($f, $type))));
    }

    /** @return array<string, mixed> état de l'abonnement d'un établissement */
    public function status(Cafe $cafe): array
    {
        $today = new \DateTimeImmutable('today');
        $active = $cafe->isPlanActive($today);
        $endsOn = $cafe->getPlanEndsOn();
        $pending = $this->em->getRepository(SubscriptionRequest::class)->findOneBy(['cafe' => $cafe, 'status' => 'pending']);

        $next = $cafe->getNextPlan();

        return [
            'next' => null === $next ? null : [
                'plan' => $next->getCode(),
                'planName' => $next->getName(),
                'startsOn' => $cafe->getNextPlanStartsOn()->format('Y-m-d'),
                'endsOn' => $cafe->getNextPlanEndsOn()->format('Y-m-d'),
            ],
            'plan' => $cafe->getPlan()?->getCode(),
            'planName' => $cafe->getPlan()?->getName(),
            'trial' => $cafe->isPlanTrial(),
            'active' => $active,
            'endsOn' => $endsOn?->format('Y-m-d'),
            'daysLeft' => $active ? (int) $today->diff($endsOn)->days + 1 : 0,
            'readOnly' => $cafe->isReadOnly($today),
            'readOnlyFrom' => $cafe->getReadOnlyFrom($today)?->format('Y-m-d'),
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
