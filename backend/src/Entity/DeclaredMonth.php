<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/**
 * Mois de TVA déclaré : ses ventes, factures et charges ne changent plus.
 * Une erreur trouvée ensuite se corrige sur le mois en cours (régularisation).
 */
#[ORM\Entity]
#[ORM\UniqueConstraint(name: 'declared_month_unique', columns: ['cafe_id', 'month'])]
class DeclaredMonth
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

    /** TVA collectée, déductible, à payer et crédit reporté, tels que déclarés (millimes) */
    #[ORM\Column]
    private int $collected;

    #[ORM\Column]
    private int $deductible;

    #[ORM\Column]
    private int $toPay;

    #[ORM\Column]
    private int $creditToCarry;

    /** Référence du dépôt (numéro de la déclaration en ligne ou du reçu) */
    #[ORM\Column(length: 60, nullable: true)]
    private ?string $reference;

    #[ORM\Column]
    private \DateTimeImmutable $declaredAt;

    #[ORM\Column(length: 120, nullable: true)]
    private ?string $declaredBy;

    public function __construct(Cafe $cafe, string $month, int $collected, int $deductible, int $toPay, int $creditToCarry, ?string $reference, ?string $declaredBy)
    {
        $this->cafe = $cafe;
        $this->month = $month;
        $this->collected = $collected;
        $this->deductible = $deductible;
        $this->toPay = $toPay;
        $this->creditToCarry = $creditToCarry;
        $this->reference = null === $reference || '' === trim($reference) ? null : mb_substr(trim($reference), 0, 60);
        $this->declaredAt = new \DateTimeImmutable();
        $this->declaredBy = null === $declaredBy ? null : mb_substr($declaredBy, 0, 120);
    }

    public function getId(): ?int { return $this->id; }
    public function getCafe(): Cafe { return $this->cafe; }
    public function getMonth(): string { return $this->month; }
    public function getCollected(): int { return $this->collected; }
    public function getDeductible(): int { return $this->deductible; }
    public function getToPay(): int { return $this->toPay; }
    public function getCreditToCarry(): int { return $this->creditToCarry; }
    public function getReference(): ?string { return $this->reference; }
    public function getDeclaredAt(): \DateTimeImmutable { return $this->declaredAt; }
    public function getDeclaredBy(): ?string { return $this->declaredBy; }
}
