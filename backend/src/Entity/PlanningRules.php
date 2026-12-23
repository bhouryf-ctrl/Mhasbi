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

    /**
     * Horaires spéciaux entre deux dates (Ramadan, saison d'été…) : mêmes services et effectifs, autres heures.
     * [{label, from: AAAA-MM-JJ, to: AAAA-MM-JJ, hours: [{start, end}] (une par service, dans l'ordre)}]
     *
     * @var list<array{label: string, from: string, to: string, hours: list<array{start: string, end: string}>}>
     */
    #[ORM\Column(type: 'json', options: ['default' => '[]'])]
    private array $periods = [];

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
    public function getPeriods(): array { return $this->periods; }
    public function setPeriods(array $periods): void { $this->periods = $periods; }

    /** Services du jour : ceux de la période spéciale qui couvre ce jour, sinon les services habituels. */
    public function shiftsOn(\DateTimeImmutable $day): array
    {
        $date = $day->format('Y-m-d');
        foreach ($this->periods as $p) {
            if ($date >= $p['from'] && $date <= $p['to']) {
                return array_map(static fn (array $s, int $i) => isset($p['hours'][$i]) ? ['start' => $p['hours'][$i]['start'], 'end' => $p['hours'][$i]['end']] + $s : $s,
                    $this->shifts, array_keys($this->shifts));
            }
        }

        return $this->shifts;
    }

    /** La période spéciale qui couvre ce jour, s'il y en a une. */
    public function periodOn(\DateTimeImmutable $day): ?array
    {
        $date = $day->format('Y-m-d');
        foreach ($this->periods as $p) {
            if ($date >= $p['from'] && $date <= $p['to']) {
                return $p;
            }
        }

        return null;
    }

    public function update(array $shifts, int $minRestHours, int $maxWeeklyHours, int $restDaysPerWeek): void
    {
        $this->shifts = $shifts;
        $this->minRestHours = $minRestHours;
        $this->maxWeeklyHours = $maxWeeklyHours;
        $this->restDaysPerWeek = $restDaysPerWeek;
    }
}
