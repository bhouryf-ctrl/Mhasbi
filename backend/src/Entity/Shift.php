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

    /** Poste tenu pendant ce service (Caissier, Serveur…). */
    #[ORM\Column(length: 40, nullable: true)]
    private ?string $post = null;

    /** Présence relevée par le gérant : present, late, absent ; null tant que personne n'a pointé. */
    #[ORM\Column(length: 10, nullable: true)]
    private ?string $attendance = null;

    #[ORM\Column(length: 120, nullable: true)]
    private ?string $attendanceNote = null;

    /** Pointage de l'employé, en minutes depuis minuit du jour du service (au-delà de 1440 : le lendemain) */
    #[ORM\Column(nullable: true)]
    private ?int $clockIn = null;

    #[ORM\Column(nullable: true)]
    private ?int $clockOut = null;

    public const ATTENDANCE = ['present', 'late', 'absent'];

    /** Minutes de retard tolérées avant de noter « en retard » */
    public const LATE_TOLERANCE = 5;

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
    public function getPost(): ?string { return $this->post; }
    public function getAttendance(): ?string { return $this->attendance; }
    public function getAttendanceNote(): ?string { return $this->attendanceNote; }

    public function setPost(?string $post): void
    {
        $post = null === $post ? null : trim($post);
        $this->post = '' === $post ? null : mb_substr((string) $post, 0, 40);
    }

    public function setAttendance(?string $status, ?string $note = null): void
    {
        if (null !== $status && !\in_array($status, self::ATTENDANCE, true)) {
            throw new \InvalidArgumentException('Présence attendue : present, late ou absent.');
        }
        $this->attendance = $status;
        $this->attendanceNote = null === $status ? null : $note;
    }

    public function getClockIn(): ?int { return $this->clockIn; }
    public function getClockOut(): ?int { return $this->clockOut; }

    /** Fin prévue, en minutes depuis minuit du jour du service (après minuit : au-delà de 1440) */
    public function plannedEnd(): int
    {
        return $this->startMinute + $this->durationMinutes();
    }

    /** Comment l'arrivée et le départ ont été vérifiés : code, position, free (sans contrôle), manager (corrigé par le gérant) */
    #[ORM\Column(length: 10, nullable: true)]
    private ?string $clockInProof = null;

    #[ORM\Column(length: 10, nullable: true)]
    private ?string $clockOutProof = null;

    public function getClockInProof(): ?string { return $this->clockInProof; }
    public function getClockOutProof(): ?string { return $this->clockOutProof; }

    /** Arrivée pointée : la présence (à l'heure ou en retard) est notée d'office. */
    public function clockIn(int $minute, ?string $proof = null): void
    {
        $this->clockIn = $minute;
        $this->clockInProof = $proof;
        $late = $this->lateMinutes();
        $this->attendance = $late > self::LATE_TOLERANCE ? 'late' : 'present';
        $this->attendanceNote = sprintf('Arrivée pointée à %s%s', self::hhmm($minute), $late > self::LATE_TOLERANCE ? sprintf(' (%d min de retard)', $late) : '');
    }

    public function clockOut(int $minute, ?string $proof = null): void
    {
        $this->clockOut = $minute;
        $this->clockOutProof = $proof;
    }

    /** Correction par le gérant (oubli de pointage) */
    public function correctClock(?int $in, ?int $out): void
    {
        if (null !== $in && null !== $out && $out <= $in) {
            throw new \InvalidArgumentException('Le départ doit être après l\'arrivée.');
        }
        $outChanged = $out !== $this->clockOut;
        $inChanged = $in !== $this->clockIn;
        $this->clockOut = $out;
        if ($outChanged) {
            $this->clockOutProof = null === $out ? null : 'manager';
        }
        if (null === $in) {
            $this->clockIn = null;
            $this->clockInProof = null;
        } else {
            $this->clockIn($in, $inChanged ? 'manager' : $this->clockInProof);
        }
    }

    public function lateMinutes(): int
    {
        return null === $this->clockIn ? 0 : max(0, $this->clockIn - $this->startMinute);
    }

    /** Parti avant la fin prévue */
    public function earlyMinutes(): int
    {
        return null === $this->clockOut ? 0 : max(0, $this->plannedEnd() - $this->clockOut);
    }

    /** Resté après la fin prévue */
    public function extraMinutes(): int
    {
        return null === $this->clockOut ? 0 : max(0, $this->clockOut - $this->plannedEnd());
    }

    /** Temps réellement travaillé (pointé), sinon le temps prévu */
    public function workedMinutes(): int
    {
        return null !== $this->clockIn && null !== $this->clockOut ? $this->clockOut - $this->clockIn : $this->durationMinutes();
    }

    public static function hhmm(int $minute): string
    {
        return sprintf('%02d:%02d', intdiv($minute % 1440, 60), $minute % 60);
    }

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
