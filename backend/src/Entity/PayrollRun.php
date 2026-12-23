<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/**
 * Campagne de paie d'un mois : qui a calculé les bulletins, qui les a validés (mot de passe redemandé).
 * Une modification après la validation (prime, heures, nouveau calcul) annule la validation.
 */
#[ORM\Entity]
#[ORM\UniqueConstraint(columns: ['cafe_id', 'month'])]
class PayrollRun
{
    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Cafe $cafe;

    /** AAAA-MM */
    #[ORM\Column(length: 7)]
    private string $month;

    #[ORM\Column(nullable: true)]
    private ?\DateTimeImmutable $computedAt = null;

    #[ORM\Column(length: 120, nullable: true)]
    private ?string $computedBy = null;

    #[ORM\Column(nullable: true)]
    private ?int $computedById = null;

    #[ORM\Column(nullable: true)]
    private ?\DateTimeImmutable $validatedAt = null;

    #[ORM\Column(length: 120, nullable: true)]
    private ?string $validatedBy = null;

    public function __construct(Cafe $cafe, string $month)
    {
        $this->cafe = $cafe;
        $this->month = $month;
    }

    public function getMonth(): string { return $this->month; }
    public function getComputedAt(): ?\DateTimeImmutable { return $this->computedAt; }
    public function getComputedBy(): ?string { return $this->computedBy; }
    public function getComputedById(): ?int { return $this->computedById; }
    public function getValidatedAt(): ?\DateTimeImmutable { return $this->validatedAt; }
    public function getValidatedBy(): ?string { return $this->validatedBy; }
    public function isValidated(): bool { return null !== $this->validatedAt; }

    public function computed(?int $userId, ?string $by): void
    {
        $this->computedAt = new \DateTimeImmutable();
        $this->computedById = $userId;
        $this->computedBy = $by;
        $this->invalidate();
    }

    public function validate(?string $by): void
    {
        $this->validatedAt = new \DateTimeImmutable();
        $this->validatedBy = $by;
    }

    public function invalidate(): void
    {
        $this->validatedAt = null;
        $this->validatedBy = null;
    }
}
