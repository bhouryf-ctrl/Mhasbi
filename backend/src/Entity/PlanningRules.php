<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/**
 * Règles de gestion du planning d'un établissement : services types, effectif nécessaire
 * par jour, repos et heures maximales. Servent à générer le planning d'un mois.
 */
#[ORM\Entity]
class PlanningRules
{
    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\OneToOne]
    #[ORM\JoinColumn(nullable: false, unique: true, onDelete: 'CASCADE')]
    private Cafe $cafe;

    /**
     * Services types : [{label, start: "07:00", end: "15:00", kind: morning|afternoon|evening, staff: [lun…dim]}].
     *
     * @var list<array{label: string, start: string, end: string, kind: string, staff: list<int>, posts?: list<array{name: string, staff: list<int>}>}>
     */
    #[ORM\Column(type: 'json')]
    private array $shifts;

    /** Repos minimum entre deux services, en heures. */
    #[ORM\Column]
    private int $minRestHours = 11;

    /** Heures maximales par semaine et par personne, quel que soit le contrat. */
    #[ORM\Column]
    private int $maxWeeklyHours = 48;

    /** Jours de repos par semaine et par personne. */
    #[ORM\Column]
    private int $restDaysPerWeek = 1;

    public function __construct(Cafe $cafe)
    {
        $this->cafe = $cafe;
        $this->shifts = self::defaults();
    }

    /** Pour un café : matin et soir tous les jours, renfort le week-end. */
    public static function defaults(): array
    {
        return [
            ['label' => 'Matin', 'start' => '07:00', 'end' => '15:00', 'kind' => 'morning', 'staff' => [1, 1, 1, 1, 1, 2, 2]],
            ['label' => 'Soir', 'start' => '15:00', 'end' => '23:00', 'kind' => 'evening', 'staff' => [1, 1, 1, 1, 2, 2, 1]],
        ];
    }

    public function getCafe(): Cafe { return $this->cafe; }
    public function getShifts(): array { return $this->shifts; }
    public function getMinRestHours(): int { return $this->minRestHours; }
    public function getMaxWeeklyHours(): int { return $this->maxWeeklyHours; }
    public function getRestDaysPerWeek(): int { return $this->restDaysPerWeek; }

    public function update(array $shifts, int $minRestHours, int $maxWeeklyHours, int $restDaysPerWeek): void
    {
        $this->shifts = $shifts;
        $this->minRestHours = $minRestHours;
        $this->maxWeeklyHours = $maxWeeklyHours;
        $this->restDaysPerWeek = $restDaysPerWeek;
    }
}
