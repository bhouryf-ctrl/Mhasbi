<?php

namespace App\Entity;

use App\Repository\SupplierRepository;
use Doctrine\ORM\Mapping as ORM;

#[ORM\Entity(repositoryClass: SupplierRepository::class)]
#[ORM\UniqueConstraint(columns: ['cafe_id', 'name'])]
class Supplier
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

    /** Matricule fiscal, utilisé pour reconnaître le fournisseur à la lecture. */
    #[ORM\Column(length: 40, nullable: true)]
    private ?string $taxId = null;

    /** Téléphone, pour l'appeler et lui envoyer les commandes. */
    #[ORM\Column(length: 30, nullable: true)]
    private ?string $phone = null;

    public function __construct(Cafe $cafe, string $name)
    {
        $this->cafe = $cafe;
        $this->name = $name;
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

    public function getPhone(): ?string
    {
        return $this->phone;
    }

    public function setPhone(?string $phone): static
    {
        $this->phone = $phone;

        return $this;
    }

    public function getTaxId(): ?string
    {
        return $this->taxId;
    }

    public function setTaxId(?string $taxId): static
    {
        $this->taxId = $taxId;

        return $this;
    }
}
