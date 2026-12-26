<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/**
 * Comptage d'un produit (passation de service ou inventaire), gardé même quand il tombe juste :
 * le contrôle anti-fuite s'en sert pour borner les périodes entre deux comptages.
 * Un comptage avec écart laisse aussi un mouvement d'inventaire dans le stock.
 */
#[ORM\Entity]
#[ORM\Index(columns: ['cafe_id', 'counted_on'])]
#[ORM\Index(columns: ['product_id', 'counted_on'])]
class StockCount
{
    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Cafe $cafe;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Product $product;

    #[ORM\Column(type: 'date_immutable')]
    private \DateTimeImmutable $countedOn;

    /** Service de la passation (« Matin », « Soir »…) ; null : inventaire de la journée. */
    #[ORM\Column(length: 30, nullable: true)]
    private ?string $service;

    /** Quantité comptée, en unité de base. */
    #[ORM\Column]
    private int $counted;

    /** Quantité attendue par le stock juste avant le comptage (après casse déclarée). */
    #[ORM\Column]
    private int $expected;

    /** Inventaire annulé : le comptage reste noté mais ne compte plus. */
    #[ORM\Column(options: ['default' => false])]
    private bool $cancelled = false;

    /** Inventaire dont ce comptage fait partie. */
    #[ORM\Column(length: 16, nullable: true)]
    private ?string $batch;

    #[ORM\Column]
    private \DateTimeImmutable $createdAt;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?User $countedBy = null;

    public function __construct(Product $product, \DateTimeImmutable $countedOn, ?string $service, int $counted, int $expected, ?string $batch = null)
    {
        $this->cafe = $product->getCafe();
        $this->product = $product;
        $this->countedOn = $countedOn;
        $this->service = $service;
        $this->counted = $counted;
        $this->expected = $expected;
        $this->batch = $batch;
        $this->createdAt = new \DateTimeImmutable();
    }

    public function getId(): ?int { return $this->id; }
    public function getProduct(): Product { return $this->product; }
    public function getCountedOn(): \DateTimeImmutable { return $this->countedOn; }
    public function getService(): ?string { return $this->service; }
    public function getCounted(): int { return $this->counted; }
    public function getExpected(): int { return $this->expected; }
    public function setExpected(int $expected): void { $this->expected = $expected; }
    public function getCreatedAt(): \DateTimeImmutable { return $this->createdAt; }
    public function getCountedBy(): ?User { return $this->countedBy; }

    public function setCountedBy(?User $user): static
    {
        $this->countedBy = $user;

        return $this;
    }
    public function isCancelled(): bool { return $this->cancelled; }
    public function cancel(): void { $this->cancelled = true; }
}
