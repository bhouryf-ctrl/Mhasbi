<?php

namespace App\Entity;

use App\Enum\BusinessType;
use App\Enum\Feature;
use Doctrine\ORM\Mapping as ORM;

/**
 * Formule d'abonnement (Essentiel, Pro, Premium ; code « complet » pour la dernière) : prix et fonctionnalités
 * ouvertes, modifiables dans le back-office. Ce tableau est la seule source des formules : la page « Abonnement »
 * l'affiche (GET /api/subscription) et le contrôle d'accès s'en sert (Cafe::hasFeature, FeatureGuardSubscriber).
 * Le prix peut changer selon l'activité, et une formule peut ne pas être proposée à une activité (activityPrices).
 * Les écrans de base (stock, factures, clôtures, tableau de bord) sont inclus dans toutes les formules.
 */
#[ORM\Entity]
class Plan
{
    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\Column(length: 20, unique: true)]
    private string $code;

    #[ORM\Column(length: 40)]
    private string $name;

    #[ORM\Column(length: 160)]
    private string $tagline = '';

    /** Prix en millimes */
    #[ORM\Column]
    private int $monthlyPrice;

    #[ORM\Column]
    private int $yearlyPrice;

    /** @var list<string> */
    #[ORM\Column(type: 'json')]
    private array $features = [];

    #[ORM\Column]
    private int $position = 0;

    /**
     * Prix propres à une activité (en millimes) ; une activité absente paie le prix général.
     *
     * @var array<string, array{offered: bool, monthlyPrice: ?int, yearlyPrice: ?int}>
     */
    #[ORM\Column(type: 'json', options: ['default' => '{}'])]
    private array $activityPrices = [];

    /**
     * Fonctions ouvertes en plus à une activité (la caisse dès l'Essentiel pour une boulangerie).
     *
     * @var array<string, list<string>>
     */
    #[ORM\Column(type: 'json', options: ['default' => '{}'])]
    private array $extraFeatures = [];

    /**
     * Fonctions de la formule absentes pour une activité (la comptabilité d'un café commence en Premium).
     *
     * @var array<string, list<string>>
     */
    #[ORM\Column(type: 'json', options: ['default' => '{}'])]
    private array $withoutFeatures = [];

    /** Photos lues automatiquement par mois ; null : pas de limite. */
    #[ORM\Column(nullable: true)]
    private ?int $photosPerMonth = null;

    /** Tickets de caisse lus par mois quand la formule lit les tickets sans lire les autres photos ; null : la limite des photos. */
    #[ORM\Column(nullable: true)]
    private ?int $ticketsPerMonth = null;

    /** @param list<Feature> $features */
    public function __construct(string $code, string $name, int $monthlyPrice, int $yearlyPrice, array $features, int $position = 0, string $tagline = '')
    {
        $this->code = $code;
        $this->name = $name;
        $this->monthlyPrice = $monthlyPrice;
        $this->yearlyPrice = $yearlyPrice;
        $this->setFeatures($features);
        $this->position = $position;
        $this->tagline = $tagline;
    }

    public function getId(): ?int { return $this->id; }
    public function getCode(): string { return $this->code; }
    public function getName(): string { return $this->name; }
    public function getTagline(): string { return $this->tagline; }
    public function getMonthlyPrice(): int { return $this->monthlyPrice; }
    public function getYearlyPrice(): int { return $this->yearlyPrice; }
    public function getPosition(): int { return $this->position; }

    /** Prix payé par une activité, en millimes */
    public function price(string $period, BusinessType $type): int
    {
        $own = $this->activityPrices[$type->value] ?? [];

        return 'year' === $period ? $own['yearlyPrice'] ?? $this->yearlyPrice : $own['monthlyPrice'] ?? $this->monthlyPrice;
    }

    public function isOfferedTo(BusinessType $type): bool
    {
        return $this->activityPrices[$type->value]['offered'] ?? true;
    }

    /** @return array<string, array{offered: bool, monthlyPrice: ?int, yearlyPrice: ?int}> */
    public function getActivityPrices(): array
    {
        return $this->activityPrices;
    }

    /** Prix vides : l'activité paie le prix général. */
    public function setActivityPrice(BusinessType $type, bool $offered, ?int $monthlyPrice, ?int $yearlyPrice): void
    {
        unset($this->activityPrices[$type->value]);
        if (!$offered || null !== $monthlyPrice || null !== $yearlyPrice) {
            $this->activityPrices[$type->value] = ['offered' => $offered, 'monthlyPrice' => $monthlyPrice, 'yearlyPrice' => $yearlyPrice];
        }
    }

    public function getPhotosPerMonth(): ?int { return $this->photosPerMonth; }

    public function setPhotosPerMonth(?int $photos): void
    {
        $this->photosPerMonth = $photos;
    }

    public function getTicketsPerMonth(): ?int { return $this->ticketsPerMonth; }

    public function setTicketsPerMonth(?int $tickets): void
    {
        $this->ticketsPerMonth = $tickets;
    }

    /** La formule ouvre-t-elle cette fonction à cette activité ? */
    public function includes(Feature $feature, BusinessType $type): bool
    {
        return \in_array($feature->value, [...$this->features, ...$this->extraFeatures[$type->value] ?? []], true)
            && !\in_array($feature->value, $this->withoutFeatures[$type->value] ?? [], true);
    }

    /** @return array<string, list<string>> */
    public function getWithoutFeatures(): array
    {
        return $this->withoutFeatures;
    }

    /** @param list<Feature> $features */
    public function setWithoutFeatures(BusinessType $type, array $features): void
    {
        unset($this->withoutFeatures[$type->value]);
        if ([] !== $features) {
            $this->withoutFeatures[$type->value] = array_values(array_unique(array_map(static fn (Feature $f) => $f->value, $features)));
        }
    }

    /** @return array<string, list<string>> */
    public function getExtraFeatures(): array
    {
        return $this->extraFeatures;
    }

    /** @param list<Feature> $features */
    public function setExtraFeatures(BusinessType $type, array $features): void
    {
        unset($this->extraFeatures[$type->value]);
        if ([] !== $features) {
            $this->extraFeatures[$type->value] = array_values(array_unique(array_map(static fn (Feature $f) => $f->value, $features)));
        }
    }

    /** @return list<string> fonctions ouvertes à toutes les activités */
    public function getFeatures(): array
    {
        return array_values(array_filter(array_map(static fn (Feature $f) => $f->value, Feature::cases()), fn (string $f) => \in_array($f, $this->features, true)));
    }

    public function update(string $name, string $tagline, int $monthlyPrice, int $yearlyPrice): void
    {
        $this->name = $name;
        $this->tagline = $tagline;
        $this->monthlyPrice = $monthlyPrice;
        $this->yearlyPrice = $yearlyPrice;
    }

    /** @param list<Feature> $features */
    public function setFeatures(array $features): void
    {
        $this->features = array_values(array_unique(array_map(static fn (Feature $f) => $f->value, $features)));
    }
}
