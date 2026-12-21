<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/** Éléments variables de la paie d'un mois : heures supplémentaires et prime exceptionnelle. */
#[ORM\Entity]
#[ORM\UniqueConstraint(columns: ['employee_id', 'month'])]
class PayrollExtra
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

    /** Heures supplémentaires du mois, en minutes. */
    #[ORM\Column(options: ['default' => 0])]
    private int $overtimeMinutes = 0;

    /** Prime exceptionnelle (millimes, brut). */
    #[ORM\Column(options: ['default' => 0])]
    private int $bonus = 0;

    #[ORM\Column(length: 80, nullable: true)]
    private ?string $bonusLabel = null;

    public function __construct(Employee $employee, string $month)
    {
        $this->cafe = $employee->getCafe();
        $this->employee = $employee;
        $this->month = $month;
    }

    public function getId(): ?int { return $this->id; }
    public function getEmployee(): Employee { return $this->employee; }
    public function getMonth(): string { return $this->month; }
    public function getOvertimeMinutes(): int { return $this->overtimeMinutes; }
    public function getBonus(): int { return $this->bonus; }
    public function getBonusLabel(): ?string { return $this->bonusLabel; }

    public function update(int $overtimeMinutes, int $bonus, ?string $bonusLabel): void
    {
        $this->overtimeMinutes = max(0, min(200 * 60, $overtimeMinutes));
        $this->bonus = max(0, $bonus);
        $this->bonusLabel = null === $bonusLabel || '' === trim($bonusLabel) ? null : trim($bonusLabel);
    }
}
