<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/**
 * Créneau de travail. Heures en minutes depuis minuit ; une fin inférieure ou égale
 * au début signifie que le service se termine le lendemain (ex. 18:00 → 02:00).
 */
#[ORM\Entity]
#[ORM\Index(columns: ['cafe_id', 'date'])]
class Shift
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

    #[ORM\Column(type: 'date_immutable')]
    private \DateTimeImmutable $date;

    #[ORM\Column]
    private int $startMinute;

    #[ORM\Column]
    private int $endMinute;

    #[ORM\Column(length: 120, nullable: true)]
    private ?string $note = null;

    public function __construct(Employee $employee, \DateTimeImmutable $date, int $startMinute, int $endMinute, ?string $note = null)
    {
        $this->cafe = $employee->getCafe();
        $this->update($employee, $date, $startMinute, $endMinute, $note);
    }

    public function update(Employee $employee, \DateTimeImmutable $date, int $startMinute, int $endMinute, ?string $note): void
    {
        foreach ([$startMinute, $endMinute] as $m) {
            if ($m < 0 || $m >= 24 * 60) {
                throw new \InvalidArgumentException('Heure invalide.');
            }
        }
        if ($startMinute === $endMinute) {
            throw new \InvalidArgumentException('Le début et la fin du service sont identiques.');
        }
        $this->employee = $employee;
        $this->date = $date;
        $this->startMinute = $startMinute;
        $this->endMinute = $endMinute;
        $this->note = $note;
    }

    public function getId(): ?int { return $this->id; }
    public function getCafe(): Cafe { return $this->cafe; }
    public function getEmployee(): Employee { return $this->employee; }
    public function getDate(): \DateTimeImmutable { return $this->date; }
    public function getStartMinute(): int { return $this->startMinute; }
    public function getEndMinute(): int { return $this->endMinute; }
    public function getNote(): ?string { return $this->note; }

    public function durationMinutes(): int
    {
        return ($this->endMinute - $this->startMinute + 24 * 60) % (24 * 60) ?: 24 * 60;
    }

    /** Début et fin absolus, en minutes depuis l'époque, pour détecter les chevauchements. */
    public function span(): array
    {
        $start = intdiv($this->date->getTimestamp(), 60) + $this->startMinute;

        return [$start, $start + $this->durationMinutes()];
    }
}
