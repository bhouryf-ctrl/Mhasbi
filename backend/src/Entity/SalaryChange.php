<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/**
 * Changement de salaire prévu à l'avance : il s'applique tout seul à la paie du mois indiqué
 * (le salaire de la fiche est remplacé à ce moment-là).
 */
#[ORM\Entity]
#[ORM\Index(columns: ['cafe_id', 'effective_month'])]
class SalaryChange
{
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

    /** Premier mois payé au nouveau salaire (AAAA-MM) */
    #[ORM\Column(length: 7)]
    private string $effectiveMonth;

    /** Nouveau salaire convenu (millimes, net ou brut selon la fiche) */
    #[ORM\Column]
    private int $monthlySalary;

    /** Salaire remplacé, noté au moment où le changement s'applique */
    #[ORM\Column(nullable: true)]
    private ?int $previousSalary = null;

    #[ORM\Column(length: 120, nullable: true)]
    private ?string $note = null;

    #[ORM\Column]
    private \DateTimeImmutable $createdAt;

    #[ORM\Column(nullable: true)]
    private ?\DateTimeImmutable $appliedAt = null;

    public function __construct(Employee $employee, string $effectiveMonth, int $monthlySalary, ?string $note)
    {
        $this->cafe = $employee->getCafe();
        $this->employee = $employee;
        $this->effectiveMonth = $effectiveMonth;
        $this->monthlySalary = $monthlySalary;
        $this->note = null === $note || '' === trim($note) ? null : trim($note);
        $this->createdAt = new \DateTimeImmutable();
    }

    public function getId(): ?int { return $this->id; }
    public function getEmployee(): Employee { return $this->employee; }
    public function getEffectiveMonth(): string { return $this->effectiveMonth; }
    public function getMonthlySalary(): int { return $this->monthlySalary; }
    public function getPreviousSalary(): ?int { return $this->previousSalary; }
    public function getNote(): ?string { return $this->note; }
    public function getAppliedAt(): ?\DateTimeImmutable { return $this->appliedAt; }

    /** Le nouveau salaire remplace celui de la fiche. */
    public function apply(): void
    {
        $this->previousSalary = $this->employee->getMonthlySalary();
        $this->employee->setContract($this->monthlySalary, $this->employee->getHiredOn());
        $this->appliedAt = new \DateTimeImmutable();
    }
}
