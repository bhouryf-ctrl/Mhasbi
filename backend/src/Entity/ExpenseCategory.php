<?php

namespace App\Entity;

use App\Repository\ExpenseCategoryRepository;
use Doctrine\ORM\Mapping as ORM;

/**
 * Catégorie de charge, reliée à un compte comptable que le comptable peut ajuster.
 */
#[ORM\Entity(repositoryClass: ExpenseCategoryRepository::class)]
#[ORM\UniqueConstraint(columns: ['cafe_id', 'name'])]
class ExpenseCategory
{
    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Cafe $cafe;

    #[ORM\Column(length: 80)]
    private string $name;

    #[ORM\Column(length: 20)]
    private string $accountCode;

    /**
     * Faux pour un décaissement qui n'est pas une charge (remboursement du capital d'un crédit) :
     * il compte en trésorerie mais pas dans le compte de résultat.
     */
    #[ORM\Column]
    private bool $operatingExpense;

    /** Catégorie réservée par l'application (« goods » : achats de marchandises). */
    #[ORM\Column(length: 20, nullable: true)]
    private ?string $systemKey = null;

    public const GOODS = 'goods';

    /** Salaires : les avances et les soldes de paie y sont enregistrés. */
    public const SALARIES = 'salaries';

    /** Retenue à la source proposée sur les paiements de cette catégorie (en %), null : aucune. Taux à faire valider par le comptable. */
    #[ORM\Column(type: 'float', nullable: true)]
    private ?float $withholdingRate = null;

    public function getWithholdingRate(): ?float
    {
        return $this->withholdingRate;
    }

    public function setWithholdingRate(?float $rate): static
    {
        $this->withholdingRate = null === $rate || $rate <= 0 ? null : min(25.0, $rate);

        return $this;
    }

    public function __construct(Cafe $cafe, string $name, string $accountCode, bool $operatingExpense = true)
    {
        $this->cafe = $cafe;
        $this->name = $name;
        $this->accountCode = $accountCode;
        $this->operatingExpense = $operatingExpense;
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

    public function getAccountCode(): string
    {
        return $this->accountCode;
    }

    public function setAccountCode(string $accountCode): static
    {
        $this->accountCode = $accountCode;

        return $this;
    }

    public function getSystemKey(): ?string
    {
        return $this->systemKey;
    }

    public function setSystemKey(?string $systemKey): static
    {
        $this->systemKey = $systemKey;

        return $this;
    }

    public function isOperatingExpense(): bool
    {
        return $this->operatingExpense;
    }

    public function setOperatingExpense(bool $operatingExpense): static
    {
        $this->operatingExpense = $operatingExpense;

        return $this;
    }
}
