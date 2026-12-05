<?php

namespace App\Entity;

use App\Enum\BusinessType;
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

    #[ORM\Column(length: 20, enumType: BusinessType::class)]
    private BusinessType $businessType = BusinessType::Cafe;

    #[ORM\Column]
    private \DateTimeImmutable $createdAt;

    /** Soldes de départ saisis par le gérant, en millimes, à la date d'ouverture de la trésorerie. */
    #[ORM\Column]
    private int $openingCash = 0;

    #[ORM\Column]
    private int $openingBank = 0;

    #[ORM\Column(type: 'date_immutable', nullable: true)]
    private ?\DateTimeImmutable $treasuryStartsOn = null;

    public function __construct(string $name, BusinessType $businessType = BusinessType::Cafe)
    {
        $this->name = $name;
        $this->businessType = $businessType;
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

    public function getBusinessType(): BusinessType
    {
        return $this->businessType;
    }

    public function setBusinessType(BusinessType $businessType): static
    {
        $this->businessType = $businessType;

        return $this;
    }

    public function getCreatedAt(): \DateTimeImmutable
    {
        return $this->createdAt;
    }

    public function getOpeningCash(): int
    {
        return $this->openingCash;
    }

    public function getOpeningBank(): int
    {
        return $this->openingBank;
    }

    /** Date à partir de laquelle la trésorerie est suivie (la veille de la première journée comptée). */
    public function getTreasuryStartsOn(): \DateTimeImmutable
    {
        return $this->treasuryStartsOn ?? \DateTimeImmutable::createFromInterface($this->createdAt)->setTime(0, 0);
    }

    public function setTreasuryOpening(int $cash, int $bank, \DateTimeImmutable $startsOn): static
    {
        $this->openingCash = $cash;
        $this->openingBank = $bank;
        $this->treasuryStartsOn = $startsOn;

        return $this;
    }
}
