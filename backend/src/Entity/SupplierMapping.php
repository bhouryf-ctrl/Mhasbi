<?php

namespace App\Entity;

use App\Repository\SupplierMappingRepository;
use App\Service\Text;
use Doctrine\ORM\Mapping as ORM;

/**
 * Correspondance apprise : désignation d'un fournisseur → produit du café,
 * avec la conversion vers l'unité de base (ex. « Café grain Lavazza 1 kg » → 1 000 g).
 */
#[ORM\Entity(repositoryClass: SupplierMappingRepository::class)]
#[ORM\UniqueConstraint(columns: ['supplier_id', 'designation_key'])]
class SupplierMapping
{
    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Supplier $supplier;

    #[ORM\Column(length: 255)]
    private string $designationKey;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Product $product;

    /** Unités de base par unité facturée. */
    #[ORM\Column(type: 'decimal', precision: 12, scale: 3)]
    private string $conversion;

    public function __construct(Supplier $supplier, string $designation, Product $product, float $conversion)
    {
        $this->supplier = $supplier;
        $this->designationKey = Text::key($designation);
        $this->product = $product;
        $this->setConversion($conversion);
    }

    public function getSupplier(): Supplier
    {
        return $this->supplier;
    }

    public function getDesignationKey(): string
    {
        return $this->designationKey;
    }

    public function getProduct(): Product
    {
        return $this->product;
    }

    public function getConversion(): float
    {
        return (float) $this->conversion;
    }

    public function update(Product $product, float $conversion): void
    {
        $this->product = $product;
        $this->setConversion($conversion);
    }

    private function setConversion(float $conversion): void
    {
        $this->conversion = number_format($conversion, 3, '.', '');
    }
}
