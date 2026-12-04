<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/**
 * Lot d'achat : une quantité entrée à une date et à un coût donnés.
 * Les lots servent à la valorisation PEPS et DEPS.
 */
#[ORM\Entity]
#[ORM\Index(columns: ['product_id', 'remaining_quantity'])]
class Lot
{
    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\ManyToOne(inversedBy: 'lots')]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Product $product;

    #[ORM\Column]
    private \DateTimeImmutable $receivedAt;

    #[ORM\Column]
    private int $initialQuantity;

    #[ORM\Column]
    private int $remainingQuantity;

    /** Coût unitaire en millimes par unité de base. */
    #[ORM\Column]
    private float $unitCost;

    public function __construct(Product $product, \DateTimeImmutable $receivedAt, int $quantity, float $unitCost)
    {
        $this->product = $product;
        $this->receivedAt = $receivedAt;
        $this->initialQuantity = $quantity;
        $this->remainingQuantity = $quantity;
        $this->unitCost = $unitCost;
    }

    public function getId(): ?int
    {
        return $this->id;
    }

    public function getProduct(): Product
    {
        return $this->product;
    }

    public function getReceivedAt(): \DateTimeImmutable
    {
        return $this->receivedAt;
    }

    public function getInitialQuantity(): int
    {
        return $this->initialQuantity;
    }

    public function getRemainingQuantity(): int
    {
        return $this->remainingQuantity;
    }

    public function getUnitCost(): float
    {
        return $this->unitCost;
    }

    /** Retire jusqu'à $quantity du lot et renvoie la quantité réellement retirée. */
    public function take(int $quantity): int
    {
        $taken = min($quantity, $this->remainingQuantity);
        $this->remainingQuantity -= $taken;

        return $taken;
    }
}
