<?php

namespace App\Entity;

use App\Enum\MovementType;
use App\Repository\StockMovementRepository;
use Doctrine\ORM\Mapping as ORM;

/**
 * Mouvement de stock, positif (entrée) ou négatif (sortie), avec sa valeur en millimes.
 */
#[ORM\Entity(repositoryClass: StockMovementRepository::class)]
#[ORM\Index(columns: ['cafe_id', 'occurred_on'])]
class StockMovement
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

    #[ORM\Column(length: 20, enumType: MovementType::class)]
    private MovementType $type;

    /** Quantité signée en unité de base. */
    #[ORM\Column]
    private int $quantity;

    /** Valeur signée en millimes. */
    #[ORM\Column]
    private int $value;

    #[ORM\Column(type: 'date_immutable')]
    private \DateTimeImmutable $occurredOn;

    #[ORM\Column(length: 255, nullable: true)]
    private ?string $reason;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?Invoice $invoice = null;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?CashClosure $closure = null;

    #[ORM\Column]
    private \DateTimeImmutable $createdAt;

    public function __construct(Product $product, MovementType $type, int $quantity, int $value, \DateTimeImmutable $occurredOn, ?string $reason = null)
    {
        $this->cafe = $product->getCafe();
        $this->product = $product;
        $this->type = $type;
        $this->quantity = $quantity;
        $this->value = $value;
        $this->occurredOn = $occurredOn;
        $this->reason = $reason;
        $this->createdAt = new \DateTimeImmutable();
    }

    public function getId(): ?int
    {
        return $this->id;
    }

    public function getProduct(): Product
    {
        return $this->product;
    }

    public function getType(): MovementType
    {
        return $this->type;
    }

    public function getQuantity(): int
    {
        return $this->quantity;
    }

    public function getValue(): int
    {
        return $this->value;
    }

    public function getOccurredOn(): \DateTimeImmutable
    {
        return $this->occurredOn;
    }

    public function getReason(): ?string
    {
        return $this->reason;
    }

    public function setInvoice(?Invoice $invoice): static
    {
        $this->invoice = $invoice;

        return $this;
    }

    public function getInvoice(): ?Invoice
    {
        return $this->invoice;
    }

    public function setClosure(?CashClosure $closure): static
    {
        $this->closure = $closure;

        return $this;
    }

    public function getClosure(): ?CashClosure
    {
        return $this->closure;
    }
}
