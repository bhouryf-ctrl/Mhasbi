<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/**
 * Objectifs de vente donnés à l'équipe pour un jour ou une semaine (du lundi au dimanche),
 * proposés par l'analyse des ventes puis validés par le gérant ou le propriétaire.
 * Les serveurs les voient avec ce qui est déjà vendu.
 */
#[ORM\Entity]
#[ORM\UniqueConstraint(name: 'team_goal_one', columns: ['cafe_id', 'period', 'starts_on'])]
class TeamGoal
{
    public const PERIODS = ['day', 'week'];

    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Cafe $cafe;

    /** « day » ou « week » */
    #[ORM\Column(length: 5)]
    private string $period;

    /** Le jour, ou le lundi de la semaine */
    #[ORM\Column(type: 'date_immutable')]
    private \DateTimeImmutable $startsOn;

    /** @var list<array{name: string, target: int}> objectif par article (en nombre de ventes) */
    #[ORM\Column(type: 'json')]
    private array $items = [];

    /** Chiffre à atteindre (TTC, millimes), vu seulement par ceux qui voient l'argent */
    #[ORM\Column(nullable: true)]
    private ?int $revenueTarget = null;

    /**
     * Part de chaque serveur, quand l'objectif est réparti dans l'équipe.
     *
     * @var list<array{employeeId: int, name: string, items: list<array{name: string, target: int}>}>|null
     */
    #[ORM\Column(type: 'json', nullable: true)]
    private ?array $shares = null;

    /** Mot du gérant à l'équipe */
    #[ORM\Column(length: 200, nullable: true)]
    private ?string $note = null;

    #[ORM\Column(length: 120)]
    private string $validatedBy = '';

    #[ORM\Column(type: 'datetime_immutable')]
    private \DateTimeImmutable $validatedAt;

    public function __construct(Cafe $cafe, string $period, \DateTimeImmutable $startsOn)
    {
        $this->cafe = $cafe;
        $this->period = $period;
        $this->startsOn = $startsOn;
        $this->validatedAt = new \DateTimeImmutable();
    }

    public function getId(): ?int { return $this->id; }
    public function getCafe(): Cafe { return $this->cafe; }
    public function getPeriod(): string { return $this->period; }
    public function getStartsOn(): \DateTimeImmutable { return $this->startsOn; }

    public function getEndsOn(): \DateTimeImmutable
    {
        return 'week' === $this->period ? $this->startsOn->modify('+6 days') : $this->startsOn;
    }

    /** @return list<array{name: string, target: int}> */
    public function getItems(): array { return $this->items; }
    public function getRevenueTarget(): ?int { return $this->revenueTarget; }

    /** @return list<array{employeeId: int, name: string, items: list<array{name: string, target: int}>}>|null */
    public function getShares(): ?array { return $this->shares; }

    /** @param list<array{employeeId: int, name: string, items: list<array{name: string, target: int}>}>|null $shares */
    public function setShares(?array $shares): static
    {
        $this->shares = $shares;

        return $this;
    }
    public function getNote(): ?string { return $this->note; }
    public function getValidatedBy(): string { return $this->validatedBy; }
    public function getValidatedAt(): \DateTimeImmutable { return $this->validatedAt; }

    /** @param list<array{name: string, target: int}> $items */
    public function validate(array $items, ?int $revenueTarget, ?string $note, string $by): static
    {
        $this->items = $items;
        $this->revenueTarget = $revenueTarget;
        $this->note = $note;
        $this->validatedBy = $by;
        $this->validatedAt = new \DateTimeImmutable();

        return $this;
    }
}
