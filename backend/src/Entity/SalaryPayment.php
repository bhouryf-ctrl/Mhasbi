<?php

namespace App\Entity;

use App\Repository\SalaryPaymentRepository;
use Doctrine\ORM\Mapping as ORM;

/**
 * Argent versé à un salarié pour un mois : avance en cours de mois ou solde en fin de mois.
 * Chaque versement est aussi une charge payée (catégorie Salaires) : il entre dans les charges
 * du mois et sort de la caisse ou de la banque le jour où il est donné.
 */
#[ORM\Entity(repositoryClass: SalaryPaymentRepository::class)]
#[ORM\Index(columns: ['cafe_id', 'month'])]
class SalaryPayment
{
    public const ADVANCE = 'advance';
    public const BALANCE = 'balance';
    /** Paie de la semaine (payé chaque semaine) */
    public const WEEK = 'week';

    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Cafe $cafe;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Employee $employee;

    /** Mois de salaire concerné, AAAA-MM. */
    #[ORM\Column(length: 7)]
    private string $month;

    #[ORM\Column(length: 10)]
    private string $kind;

    /** Lundi de la semaine payée (versement de la semaine) */
    #[ORM\Column(type: 'date_immutable', nullable: true)]
    private ?\DateTimeImmutable $weekStart = null;

    #[ORM\OneToOne(cascade: ['persist', 'remove'])]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Expense $expense;

    public function __construct(Employee $employee, string $month, string $kind, Expense $expense, ?\DateTimeImmutable $weekStart = null)
    {
        $this->weekStart = $weekStart;
        $this->cafe = $employee->getCafe();
        $this->employee = $employee;
        $this->month = $month;
        $this->kind = $kind;
        $this->expense = $expense;
    }

    public function getId(): ?int { return $this->id; }
    public function getEmployee(): Employee { return $this->employee; }
    public function getMonth(): string { return $this->month; }

    /**
     * Mois où le versement est retiré du salaire. Après un départ, il n'y a plus de salaire :
     * les parts d'une avance étalée prévues pour les mois suivants sont retirées du solde de tout compte.
     */
    public function getCountedMonth(): string
    {
        $left = $this->employee->getLeftOn()?->format('Y-m');

        return null === $left ? $this->month : min($this->month, $left);
    }

    public function getKind(): string { return $this->kind; }
    public function getWeekStart(): ?\DateTimeImmutable { return $this->weekStart; }
    public function getExpense(): Expense { return $this->expense; }
    public function getAmount(): int { return $this->expense->getAmountInclTax(); }
    public function getPaidOn(): \DateTimeImmutable { return $this->expense->getPaidOn() ?? $this->expense->getIncurredOn(); }
}
