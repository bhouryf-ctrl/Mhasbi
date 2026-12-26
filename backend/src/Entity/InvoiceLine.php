<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/**
 * Ligne de facture telle que lue puis corrigée par le gérant.
 */
#[ORM\Entity]
class InvoiceLine
{
    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\ManyToOne(inversedBy: 'lines')]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Invoice $invoice;

    #[ORM\Column]
    private int $position = 0;

    #[ORM\Column(length: 255)]
    private string $designation;

    /** Quantité facturée, dans l'unité du fournisseur (peut être décimale : 2,5 kg). */
    #[ORM\Column(type: 'decimal', precision: 12, scale: 3)]
    private string $quantity;

    #[ORM\Column(length: 20, nullable: true)]
    private ?string $unit;

    /** Prix unitaire HT en millimes. */
    #[ORM\Column]
    private int $unitPrice;

    /** Total HT de la ligne en millimes. */
    #[ORM\Column]
    private int $total;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?Product $product = null;

    /** Unités de base du produit par unité facturée. */
    #[ORM\Column(type: 'decimal', precision: 12, scale: 3, nullable: true)]
    private ?string $conversion = null;

    /** Faux : cette ligne n'entre pas dans le stock (choix du gérant). */
    #[ORM\Column(options: ['default' => true])]
    private bool $tracked = true;

    /** Taux de TVA de la ligne, quand le gérant l'a saisi. */
    #[ORM\Column(type: 'smallint', nullable: true)]
    private ?int $vatRate = null;

    /** @var array<string, float> */
    #[ORM\Column(type: 'json')]
    private array $confidence = [];

    /** @param array<string, float> $confidence */
    public function __construct(string $designation, float $quantity, ?string $unit, int $unitPrice, int $total, array $confidence = [])
    {
        $this->designation = trim($designation);
        $this->quantity = number_format($quantity, 3, '.', '');
        $this->unit = $unit;
        $this->unitPrice = $unitPrice;
        $this->total = $total;
        $this->confidence = $confidence;
    }

    /** @internal appelé par Invoice::addLine() */
    public function attachTo(Invoice $invoice, int $position): void
    {
        $this->invoice = $invoice;
        $this->position = $position;
    }

    public function getId(): ?int
    {
        return $this->id;
    }

    public function getInvoice(): Invoice
    {
        return $this->invoice;
    }

    public function getPosition(): int
    {
        return $this->position;
    }

    public function getDesignation(): string
    {
        return $this->designation;
    }

    public function getQuantity(): float
    {
        return (float) $this->quantity;
    }

    public function getUnit(): ?string
    {
        return $this->unit;
    }

    public function getUnitPrice(): int
    {
        return $this->unitPrice;
    }

    public function getTotal(): int
    {
        return $this->total;
    }

    public function getProduct(): ?Product
    {
        return $this->product;
    }

    public function getConversion(): ?float
    {
        return null === $this->conversion ? null : (float) $this->conversion;
    }

    public function mapTo(?Product $product, ?float $conversion): static
    {
        $this->product = $product;
        $this->conversion = null === $conversion ? null : number_format($conversion, 3, '.', '');

        return $this;
    }

    public function isTracked(): bool
    {
        return $this->tracked;
    }

    public function setTracked(bool $tracked): static
    {
        $this->tracked = $tracked;

        return $this;
    }

    public function getVatRate(): ?int
    {
        return $this->vatRate;
    }

    public function setVatRate(?int $vatRate): static
    {
        $this->vatRate = $vatRate;

        return $this;
    }

    /** Quantité reçue en unité de base du produit. */
    public function getBaseQuantity(): ?int
    {
        $conversion = $this->getConversion();

        return null === $conversion ? null : (int) round($this->getQuantity() * $conversion);
    }

    /** @return array<string, float> */
    public function getConfidence(): array
    {
        return $this->confidence;
    }
}
