<?php

namespace App\Entity;

use App\Enum\Unit;
use App\Repository\ProductRepository;
use Doctrine\Common\Collections\ArrayCollection;
use Doctrine\Common\Collections\Collection;
use Doctrine\ORM\Mapping as ORM;

/**
 * Produit tenu en stock (ingrédient ou article revendu tel quel).
 * La quantité est un entier dans l'unité de base (g, ml ou unité).
 */
#[ORM\Entity(repositoryClass: ProductRepository::class)]
#[ORM\UniqueConstraint(columns: ['cafe_id', 'name'])]
class Product
{
    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Cafe $cafe;

    #[ORM\Column(length: 120)]
    private string $name;

    #[ORM\Column(length: 3, enumType: Unit::class)]
    private Unit $unit;

    /** Stock théorique courant, en unité de base. Peut devenir négatif si une facture manque. */
    #[ORM\Column]
    private int $quantity = 0;

    /** Coût moyen pondéré courant, en millimes par unité de base (utilisé par le CMUP). */
    #[ORM\Column]
    private float $averageCost = 0.0;

    /** Dernier coût d'achat connu, en millimes par unité de base. */
    #[ORM\Column]
    private float $lastCost = 0.0;

    /** Seuil minimum d'alerte, en unité de base. */
    #[ORM\Column]
    private int $minThreshold = 0;

    /**
     * Contenance d'un contenant (ex. 700 ml pour une bouteille de sirop de 70 cl) :
     * sert à afficher les contenants pleins et le reste du contenant entamé.
     */
    #[ORM\Column(nullable: true)]
    private ?int $containerSize = null;

    /** Compté à chaque fin de service (verres, chicha…) : restant et casse, passés au service suivant. */
    #[ORM\Column(options: ['default' => false])]
    private bool $shiftCheck = false;

    /** Contrôle anti-fuite : écart toléré, en % de la consommation attendue (5 % par défaut). */
    #[ORM\Column(type: 'smallint', options: ['default' => 5])]
    private int $leakTolerance = 5;

    /** Fournisseur choisi par le gérant ; sans choix, celui de la dernière facture. */
    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?Supplier $supplier = null;

    /** @var Collection<int, Lot> */
    #[ORM\OneToMany(targetEntity: Lot::class, mappedBy: 'product', cascade: ['persist'])]
    #[ORM\OrderBy(['receivedAt' => 'ASC', 'id' => 'ASC'])]
    private Collection $lots;

    public function __construct(Cafe $cafe, string $name, Unit $unit)
    {
        $this->cafe = $cafe;
        $this->name = $name;
        $this->unit = $unit;
        $this->lots = new ArrayCollection();
    }

    public function getId(): ?int
    {
        return $this->id;
    }

    public function getCafe(): Cafe
    {
        return $this->cafe;
    }

    public function getName(): string
    {
        return $this->name;
    }

    public function setName(string $name): static
    {
        $this->name = $name;

        return $this;
    }

    public function getUnit(): Unit
    {
        return $this->unit;
    }

    public function getQuantity(): int
    {
        return $this->quantity;
    }

    /** Réservé aux services de stock : passer par StockValuator. */
    public function setQuantity(int $quantity): void
    {
        $this->quantity = $quantity;
    }

    public function getAverageCost(): float
    {
        return $this->averageCost;
    }

    public function setAverageCost(float $averageCost): void
    {
        $this->averageCost = $averageCost;
    }

    public function getLastCost(): float
    {
        return $this->lastCost;
    }

    public function setLastCost(float $lastCost): void
    {
        $this->lastCost = $lastCost;
    }

    public function getSupplier(): ?Supplier
    {
        return $this->supplier;
    }

    public function setSupplier(?Supplier $supplier): static
    {
        $this->supplier = $supplier;

        return $this;
    }

    public function getMinThreshold(): int
    {
        return $this->minThreshold;
    }

    public function setMinThreshold(int $minThreshold): static
    {
        $this->minThreshold = max(0, $minThreshold);

        return $this;
    }

    public function isBelowThreshold(): bool
    {
        return $this->minThreshold > 0 && $this->quantity < $this->minThreshold;
    }

    public function getContainerSize(): ?int
    {
        return $this->containerSize;
    }

    public function getLeakTolerance(): int
    {
        return $this->leakTolerance;
    }

    public function setLeakTolerance(int $percent): static
    {
        $this->leakTolerance = max(1, min(50, $percent));

        return $this;
    }

    public function isShiftCheck(): bool
    {
        return $this->shiftCheck;
    }

    public function setShiftCheck(bool $shiftCheck): static
    {
        $this->shiftCheck = $shiftCheck;

        return $this;
    }

    public function setContainerSize(?int $containerSize): static
    {
        $this->containerSize = $containerSize > 0 ? $containerSize : null;

        return $this;
    }

    /** @return Collection<int, Lot> */
    public function getLots(): Collection
    {
        return $this->lots;
    }

    public function addLot(Lot $lot): void
    {
        $this->lots->add($lot);
    }
}
