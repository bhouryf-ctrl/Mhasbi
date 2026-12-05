<?php

namespace App\Entity;

use App\Enum\PaymentMethod;
use App\Repository\RecurringExpenseRepository;
use Doctrine\ORM\Mapping as ORM;

/**
 * Charge saisie une fois et générée chaque mois (loyer, salaires, abonnement internet…).
 */
#[ORM\Entity(repositoryClass: RecurringExpenseRepository::class)]
class RecurringExpense
{
    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Cafe $cafe;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false)]
    private ExpenseCategory $category;

    #[ORM\Column(length: 160)]
    private string $label;

    #[ORM\Column]
    private int $amountExclTax;

    #[ORM\Column]
    private int $vat = 0;

    /** Jour du mois (1 à 28) où la charge est due. */
    #[ORM\Column]
    private int $dayOfMonth;

    #[ORM\Column(length: 20, nullable: true, enumType: PaymentMethod::class)]
    private ?PaymentMethod $paymentMethod = null;

    /** Prélèvement automatique : la charge générée est marquée payée à son échéance. */
    #[ORM\Column]
    private bool $paidAutomatically = false;

    #[ORM\Column(type: 'date_immutable')]
    private \DateTimeImmutable $startsOn;

    #[ORM\Column]
    private bool $active = true;

    public function __construct(ExpenseCategory $category, string $label, int $amountExclTax, int $dayOfMonth, \DateTimeImmutable $startsOn)
    {
        $this->cafe = $category->getCafe();
        $this->category = $category;
        $this->label = $label;
        $this->amountExclTax = $amountExclTax;
        $this->setDayOfMonth($dayOfMonth);
        $this->startsOn = $startsOn;
    }

    public function getId(): ?int
    {
        return $this->id;
    }

    public function getCafe(): Cafe
    {
        return $this->cafe;
    }

    public function getCategory(): ExpenseCategory
    {
        return $this->category;
    }

    public function setCategory(ExpenseCategory $category): static
    {
        $this->category = $category;

        return $this;
    }

    public function getLabel(): string
    {
        return $this->label;
    }

    public function setLabel(string $label): static
    {
        $this->label = $label;

        return $this;
    }

    public function getAmountExclTax(): int
    {
        return $this->amountExclTax;
    }

    public function getVat(): int
    {
        return $this->vat;
    }

    public function setAmounts(int $exclTax, int $vat): static
    {
        $this->amountExclTax = $exclTax;
        $this->vat = $vat;

        return $this;
    }

    public function getDayOfMonth(): int
    {
        return $this->dayOfMonth;
    }

    public function setDayOfMonth(int $day): static
    {
        $this->dayOfMonth = max(1, min(28, $day));

        return $this;
    }

    public function getPaymentMethod(): ?PaymentMethod
    {
        return $this->paymentMethod;
    }

    public function isPaidAutomatically(): bool
    {
        return $this->paidAutomatically;
    }

    public function setPayment(?PaymentMethod $method, bool $automatic): static
    {
        $this->paymentMethod = $method;
        $this->paidAutomatically = null !== $method && $automatic;

        return $this;
    }

    public function getStartsOn(): \DateTimeImmutable
    {
        return $this->startsOn;
    }

    public function isActive(): bool
    {
        return $this->active;
    }

    public function setActive(bool $active): static
    {
        $this->active = $active;

        return $this;
    }
}
