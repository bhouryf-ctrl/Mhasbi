<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/** Membre de l'équipe : planning et paie. */
#[ORM\Entity]
class Employee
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

    /** Poste : serveur, barman, caissier, cuisinier… */
    #[ORM\Column(length: 60, nullable: true)]
    private ?string $role = null;

    #[ORM\Column(length: 30, nullable: true)]
    private ?string $phone = null;

    /** Heures prévues au contrat par semaine, pour signaler les dépassements. */
    #[ORM\Column(nullable: true)]
    private ?int $weeklyHours = null;

    #[ORM\Column]
    private bool $active = true;

    /** Salaire mensuel convenu, en millimes : proposé chaque mois, à confirmer ou ajuster. */
    #[ORM\Column(nullable: true)]
    private ?int $monthlySalary = null;

    #[ORM\Column(type: 'date_immutable', nullable: true)]
    private ?\DateTimeImmutable $hiredOn = null;

    public function __construct(Cafe $cafe, string $name)
    {
        $this->cafe = $cafe;
        $this->name = $name;
    }

    public function getId(): ?int { return $this->id; }
    public function getCafe(): Cafe { return $this->cafe; }
    public function getName(): string { return $this->name; }
    public function getRole(): ?string { return $this->role; }
    public function getPhone(): ?string { return $this->phone; }
    public function getWeeklyHours(): ?int { return $this->weeklyHours; }
    public function isActive(): bool { return $this->active; }

    public function getMonthlySalary(): ?int { return $this->monthlySalary; }
    public function getHiredOn(): ?\DateTimeImmutable { return $this->hiredOn; }

    public function setContract(?int $monthlySalary, ?\DateTimeImmutable $hiredOn): void
    {
        $this->monthlySalary = $monthlySalary;
        $this->hiredOn = $hiredOn;
    }

    public function update(string $name, ?string $role, ?string $phone, ?int $weeklyHours, bool $active): void
    {
        $this->name = $name;
        $this->role = $role;
        $this->phone = $phone;
        $this->weeklyHours = $weeklyHours;
        $this->active = $active;
    }
}
