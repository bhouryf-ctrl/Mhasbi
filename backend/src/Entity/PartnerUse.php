<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/**
 * Un passage avec remise partenaire : prix normal, remise, prix payé, partenaire et membre.
 * Rattaché à une journée et à une caisse (service, ou « Commandes à table ») : la caisse
 * attendue en tient compte, la remise n'est jamais comptée comme une fuite.
 */
#[ORM\Entity]
#[ORM\Index(columns: ['cafe_id', 'used_on'], name: 'IDX_PARTNER_USE_DAY')]
#[ORM\Index(columns: ['partner_id', 'used_on'], name: 'IDX_PARTNER_USE_PARTNER')]
class PartnerUse
{
    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\Column]
    private \DateTimeImmutable $createdAt;

    /** Encaissement du relevé mensuel (facturation au mois) */
    #[ORM\Column(type: 'date_immutable', nullable: true)]
    private ?\DateTimeImmutable $settledOn = null;

    public const SOURCE_SALE = 'sale';
    public const SOURCE_MENU = 'menu';

    /**
     * @param list<array{label: string, quantity: int, amount: int, discount: int}> $lines
     */
    public function __construct(
        #[ORM\ManyToOne]
        #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
        private Cafe $cafe,
        #[ORM\ManyToOne]
        #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
        private Partner $partner,
        #[ORM\ManyToOne]
        #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
        private ?PartnerMember $member,
        #[ORM\Column(type: 'date_immutable')]
        private \DateTimeImmutable $usedOn,
        #[ORM\Column(length: 30)]
        private string $register,
        /** sale (Compter les ventes) ou menu (carte en ligne) */
        #[ORM\Column(length: 10)]
        private string $source,
        #[ORM\Column]
        private int $normalTotal,
        #[ORM\Column]
        private int $discount,
        /** Ce que le client paie (au prix remisé) ou ce qui sera facturé au partenaire */
        #[ORM\Column]
        private int $paid,
        /** discounted ou monthly, figé au moment du passage */
        #[ORM\Column(length: 12)]
        private string $payment,
        #[ORM\Column(type: 'json')]
        private array $lines = [],
        /** Code ou téléphone donné, pour la limite par jour sans liste de membres */
        #[ORM\Column(length: 30, nullable: true)]
        private ?string $identifier = null,
        #[ORM\ManyToOne]
        #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
        private ?TableOrder $order = null,
        #[ORM\ManyToOne]
        #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
        private ?User $createdBy = null,
    ) {
        $this->createdAt = new \DateTimeImmutable();
    }

    public function getId(): ?int { return $this->id; }
    public function getCafe(): Cafe { return $this->cafe; }
    public function getPartner(): Partner { return $this->partner; }
    public function getMember(): ?PartnerMember { return $this->member; }
    public function getUsedOn(): \DateTimeImmutable { return $this->usedOn; }
    public function getRegister(): string { return $this->register; }
    public function getSource(): string { return $this->source; }
    public function getNormalTotal(): int { return $this->normalTotal; }
    public function getDiscount(): int { return $this->discount; }
    public function getPaid(): int { return $this->paid; }
    public function getPayment(): string { return $this->payment; }
    public function getLines(): array { return $this->lines; }
    public function getIdentifier(): ?string { return $this->identifier; }
    public function getOrder(): ?TableOrder { return $this->order; }
    public function getCreatedBy(): ?User { return $this->createdBy; }
    public function getCreatedAt(): \DateTimeImmutable { return $this->createdAt; }
    public function getSettledOn(): ?\DateTimeImmutable { return $this->settledOn; }
    public function setSettledOn(?\DateTimeImmutable $d): static { $this->settledOn = $d; return $this; }

    /** Ce qui n'entre pas dans le tiroir le jour même : la remise, et tout le passage s'il est facturé au mois. */
    public function getCashDeduction(): int
    {
        return Partner::PAY_MONTHLY === $this->payment ? $this->normalTotal : $this->discount;
    }
}
