<?php

namespace App\Entity;

use App\Repository\ExpenseRepository;
use Doctrine\ORM\Mapping as ORM;

/**
 * Charge saisie sans facture scannée : loyer, salaires, remboursement de crédit…
 * Montants en millimes.
 */
#[ORM\Entity(repositoryClass: ExpenseRepository::class)]
#[ORM\Index(columns: ['cafe_id', 'incurred_on'])]
#[ORM\UniqueConstraint(columns: ['recurring_id', 'period'])]
class Expense
{
    use Payable;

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

    #[ORM\Column(type: 'date_immutable')]
    private \DateTimeImmutable $incurredOn;

    #[ORM\Column]
    private int $amountExclTax;

    #[ORM\Column]
    private int $vat;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?RecurringExpense $recurring = null;

    /** Mois généré (AAAA-MM) pour une charge récurrente : empêche de la générer deux fois. */
    #[ORM\Column(length: 7, nullable: true)]
    private ?string $period = null;

    public function __construct(ExpenseCategory $category, string $label, \DateTimeImmutable $incurredOn, int $amountExclTax, int $vat = 0)
    {
        $this->cafe = $category->getCafe();
        $this->category = $category;
        $this->label = $label;
        $this->incurredOn = $incurredOn;
        $this->amountExclTax = $amountExclTax;
        $this->vat = $vat;
    }

    public static function fromRecurring(RecurringExpense $recurring, \DateTimeImmutable $date): self
    {
        $expense = new self($recurring->getCategory(), $recurring->getLabel(), $date, $recurring->getAmountExclTax(), $recurring->getVat());
        $expense->recurring = $recurring;
        $expense->period = $date->format('Y-m');
        $expense->setDueDate($date);
        if (null !== $recurring->getPaymentMethod() && $recurring->isPaidAutomatically()) {
            $expense->markPaid($date, $recurring->getPaymentMethod());
        }

        return $expense;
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

    public function getIncurredOn(): \DateTimeImmutable
    {
        return $this->incurredOn;
    }

    public function setIncurredOn(\DateTimeImmutable $incurredOn): static
    {
        $this->incurredOn = $incurredOn;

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

    public function getAmountInclTax(): int
    {
        return $this->amountExclTax + $this->vat;
    }

    public function setAmounts(int $exclTax, int $vat): static
    {
        $this->amountExclTax = $exclTax;
        $this->vat = $vat;

        return $this;
    }

    public function getRecurring(): ?RecurringExpense
    {
        return $this->recurring;
    }
}
