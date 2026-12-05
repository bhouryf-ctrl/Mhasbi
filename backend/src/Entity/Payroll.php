<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/** Salaire d'un salarié pour un mois, renseigné par le gérant (il peut changer d'un mois à l'autre). */
#[ORM\Entity]
#[ORM\UniqueConstraint(columns: ['employee_id', 'month'])]
class Payroll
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

    /** AAAA-MM */
    #[ORM\Column(length: 7)]
    private string $month;

    /** Salaire du mois en millimes : salaire convenu, heures en plus, absences, prime… */
    #[ORM\Column]
    private int $salary;

    #[ORM\Column(length: 200, nullable: true)]
    private ?string $note = null;

    public function __construct(Employee $employee, string $month, int $salary)
    {
        $this->cafe = $employee->getCafe();
        $this->employee = $employee;
        $this->month = $month;
        $this->salary = $salary;
    }

    public function getId(): ?int { return $this->id; }
    public function getEmployee(): Employee { return $this->employee; }
    public function getMonth(): string { return $this->month; }
    public function getSalary(): int { return $this->salary; }
    public function getNote(): ?string { return $this->note; }

    public function update(int $salary, ?string $note): void
    {
        $this->salary = $salary;
        $this->note = $note;
    }
}
