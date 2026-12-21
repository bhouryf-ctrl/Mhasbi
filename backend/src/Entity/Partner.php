<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/**
 * Partenaire (entreprise, club, école…) dont les membres ont une remise : en % ou en montant fixe,
 * sur toute la carte ou certaines catégories / certains articles, certains jours et heures,
 * avec un plafond et un nombre d'utilisations par jour. Payée au prix remisé, ou facturée au mois.
 */
#[ORM\Entity]
#[ORM\Index(columns: ['cafe_id'], name: 'IDX_PARTNER_CAFE')]
#[ORM\UniqueConstraint(name: 'UNIQ_PARTNER_CODE', columns: ['cafe_id', 'code'])]
class Partner
{
    public const PERCENT = 'percent';
    public const FIXED = 'fixed';
    public const PAY_DISCOUNTED = 'discounted';
    public const PAY_MONTHLY = 'monthly';

    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Cafe $cafe;

    #[ORM\Column(length: 80)]
    private string $name;

    #[ORM\Column(length: 80, nullable: true)]
    private ?string $contactName = null;

    #[ORM\Column(length: 30, nullable: true)]
    private ?string $phone = null;

    /** Logo en image (data URL réduite par l'app), facultatif */
    #[ORM\Column(type: 'text', nullable: true)]
    private ?string $logo = null;

    #[ORM\Column(length: 10)]
    private string $discountType = self::PERCENT;

    /** Pourcentage (1 à 100) ou montant fixe en millimes */
    #[ORM\Column]
    private int $discountValue = 10;

    /** all, categories ou articles */
    #[ORM\Column(length: 12)]
    private string $scope = 'all';

    /** Catégories (noms) ou articles (identifiants) concernés */
    #[ORM\Column(type: 'json')]
    private array $scopeItems = [];

    /** Jours de la semaine (1 = lundi … 7 = dimanche) ; vide = tous les jours */
    #[ORM\Column(type: 'json')]
    private array $days = [];

    /** Plage horaire en minutes depuis minuit ; null = toute la journée */
    #[ORM\Column(type: 'smallint', nullable: true)]
    private ?int $startMinute = null;

    #[ORM\Column(type: 'smallint', nullable: true)]
    private ?int $endMinute = null;

    /** Remise maximale par passage, en millimes ; null = sans plafond */
    #[ORM\Column(nullable: true)]
    private ?int $cap = null;

    /** Passages par jour et par membre (ou par code) ; null = sans limite */
    #[ORM\Column(type: 'smallint', nullable: true)]
    private ?int $usesPerDay = null;

    #[ORM\Column(type: 'date_immutable', nullable: true)]
    private ?\DateTimeImmutable $startsOn = null;

    #[ORM\Column(type: 'date_immutable', nullable: true)]
    private ?\DateTimeImmutable $endsOn = null;

    #[ORM\Column(length: 12)]
    private string $payment = self::PAY_DISCOUNTED;

    /** Code à donner en caisse ou sur la carte en ligne (ex. ORANGE20) */
    #[ORM\Column(length: 30)]
    private string $code;

    /** Liste de membres obligatoire (sinon le code suffit) */
    #[ORM\Column(options: ['default' => false])]
    private bool $membersOnly = false;

    #[ORM\Column(options: ['default' => true])]
    private bool $active = true;

    #[ORM\Column]
    private \DateTimeImmutable $createdAt;

    public function __construct(Cafe $cafe, string $name, string $code)
    {
        $this->cafe = $cafe;
        $this->name = $name;
        $this->code = $code;
        $this->createdAt = new \DateTimeImmutable();
    }

    public function getId(): ?int { return $this->id; }
    public function getCafe(): Cafe { return $this->cafe; }
    public function getName(): string { return $this->name; }
    public function setName(string $v): static { $this->name = $v; return $this; }
    public function getContactName(): ?string { return $this->contactName; }
    public function setContactName(?string $v): static { $this->contactName = $v; return $this; }
    public function getPhone(): ?string { return $this->phone; }
    public function setPhone(?string $v): static { $this->phone = $v; return $this; }
    public function getLogo(): ?string { return $this->logo; }
    public function setLogo(?string $v): static { $this->logo = $v; return $this; }
    public function getDiscountType(): string { return $this->discountType; }
    public function getDiscountValue(): int { return $this->discountValue; }
    public function setDiscount(string $type, int $value): static { $this->discountType = $type; $this->discountValue = $value; return $this; }
    public function getScope(): string { return $this->scope; }
    /** @return list<string|int> */
    public function getScopeItems(): array { return $this->scopeItems; }
    public function setScope(string $scope, array $items): static { $this->scope = $scope; $this->scopeItems = array_values($items); return $this; }
    /** @return list<int> */
    public function getDays(): array { return $this->days; }
    public function setDays(array $days): static { $this->days = array_values($days); return $this; }
    public function getStartMinute(): ?int { return $this->startMinute; }
    public function getEndMinute(): ?int { return $this->endMinute; }
    public function setHours(?int $start, ?int $end): static { $this->startMinute = $start; $this->endMinute = $end; return $this; }
    public function getCap(): ?int { return $this->cap; }
    public function setCap(?int $v): static { $this->cap = $v; return $this; }
    public function getUsesPerDay(): ?int { return $this->usesPerDay; }
    public function setUsesPerDay(?int $v): static { $this->usesPerDay = $v; return $this; }
    public function getStartsOn(): ?\DateTimeImmutable { return $this->startsOn; }
    public function getEndsOn(): ?\DateTimeImmutable { return $this->endsOn; }
    public function setDates(?\DateTimeImmutable $from, ?\DateTimeImmutable $to): static { $this->startsOn = $from; $this->endsOn = $to; return $this; }
    public function getPayment(): string { return $this->payment; }
    public function setPayment(string $v): static { $this->payment = $v; return $this; }
    public function getCode(): string { return $this->code; }
    public function setCode(string $v): static { $this->code = $v; return $this; }
    public function isMembersOnly(): bool { return $this->membersOnly; }
    public function setMembersOnly(bool $v): static { $this->membersOnly = $v; return $this; }
    public function isActive(): bool { return $this->active; }
    public function setActive(bool $v): static { $this->active = $v; return $this; }
    public function getCreatedAt(): \DateTimeImmutable { return $this->createdAt; }
}
