<?php

namespace App\Entity;

use App\Enum\ValuationMethod;
use App\Repository\CafeRepository;
use Doctrine\ORM\Mapping as ORM;

/**
 * Un café client : l'unité d'isolation des données.
 * Toute entité métier est rattachée à un café, directement ou par son parent.
 */
#[ORM\Entity(repositoryClass: CafeRepository::class)]
class Cafe
{
    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\Column(length: 120)]
    private string $name;

    /** Jeton public du menu QR : stable, non devinable, indépendant du nom. */
    #[ORM\Column(length: 32, unique: true)]
    private string $menuToken;

    #[ORM\Column(length: 10, enumType: ValuationMethod::class)]
    private ValuationMethod $valuationMethod = ValuationMethod::Fifo;

    #[ORM\Column]
    private \DateTimeImmutable $createdAt;

    public function __construct(string $name)
    {
        $this->name = $name;
        $this->menuToken = bin2hex(random_bytes(16));
        $this->createdAt = new \DateTimeImmutable();
    }

    public function getId(): ?int
    {
        return $this->id;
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

    public function getMenuToken(): string
    {
        return $this->menuToken;
    }

    public function getValuationMethod(): ValuationMethod
    {
        return $this->valuationMethod;
    }

    public function setValuationMethod(ValuationMethod $valuationMethod): static
    {
        $this->valuationMethod = $valuationMethod;

        return $this;
    }

    public function getCreatedAt(): \DateTimeImmutable
    {
        return $this->createdAt;
    }
}
