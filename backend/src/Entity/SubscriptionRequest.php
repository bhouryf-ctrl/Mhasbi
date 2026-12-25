<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/**
 * Demande d'abonnement faite par le propriétaire : il choisit une formule et paie (virement, D17, espèces) ;
 * l'éditeur confirme le paiement dans le back-office, ce qui active la formule.
 */
#[ORM\Entity]
#[ORM\Index(columns: ['status'])]
// Une seule demande en attente par établissement, même avec des envois simultanés
#[ORM\UniqueConstraint(name: 'subscription_request_one_pending', columns: ['cafe_id'], options: ['where' => "status = 'pending'"])]
class SubscriptionRequest
{
    public const PERIODS = ['month', 'year'];
    public const METHODS = ['transfer' => 'Virement bancaire', 'd17' => 'D17', 'cash' => 'Espèces'];

    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Cafe $cafe;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false)]
    private Plan $plan;

    #[ORM\Column(length: 10)]
    private string $period;

    /** Montant à payer en millimes, figé au moment de la demande */
    #[ORM\Column]
    private int $amount;

    #[ORM\Column(length: 10)]
    private string $method;

    /** Référence du virement ou du paiement D17, message au besoin */
    #[ORM\Column(length: 200, nullable: true)]
    private ?string $reference;

    /** pending, confirmed, rejected, cancelled */
    #[ORM\Column(length: 10)]
    private string $status = 'pending';

    #[ORM\Column(length: 180)]
    private string $requestedBy;

    #[ORM\Column]
    private \DateTimeImmutable $createdAt;

    #[ORM\Column(nullable: true)]
    private ?\DateTimeImmutable $decidedAt = null;

    /** Motif d'un refus, visible par le propriétaire */
    #[ORM\Column(length: 200, nullable: true)]
    private ?string $note = null;

    public function __construct(Cafe $cafe, Plan $plan, string $period, string $method, ?string $reference, string $requestedBy)
    {
        $this->cafe = $cafe;
        $this->plan = $plan;
        $this->period = $period;
        $this->amount = $plan->price($period, $cafe->getBusinessType());
        $this->method = $method;
        $this->reference = $reference;
        $this->requestedBy = $requestedBy;
        $this->createdAt = new \DateTimeImmutable();
    }

    public function getId(): ?int { return $this->id; }
    public function getCafe(): Cafe { return $this->cafe; }
    public function getPlan(): Plan { return $this->plan; }
    public function getPeriod(): string { return $this->period; }
    public function getAmount(): int { return $this->amount; }
    public function getMethod(): string { return $this->method; }
    public function getReference(): ?string { return $this->reference; }
    public function getStatus(): string { return $this->status; }
    public function getRequestedBy(): string { return $this->requestedBy; }
    public function getCreatedAt(): \DateTimeImmutable { return $this->createdAt; }
    public function getDecidedAt(): ?\DateTimeImmutable { return $this->decidedAt; }
    public function getNote(): ?string { return $this->note; }

    public function isPending(): bool
    {
        return 'pending' === $this->status;
    }

    public function decide(string $status, ?string $note = null): void
    {
        $this->status = $status;
        $this->note = $note;
        $this->decidedAt = new \DateTimeImmutable();
    }
}
