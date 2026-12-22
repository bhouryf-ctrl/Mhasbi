<?php

namespace App\Entity;

use Doctrine\DBAL\Types\Types;
use Doctrine\ORM\Mapping as ORM;

/**
 * Pourboires d'un service ou d'une journée, partagés entre les personnes présentes.
 * Ce n'est pas l'argent de l'établissement : rien ne passe dans la caisse ni dans la paie.
 */
#[ORM\Entity]
#[ORM\Index(columns: ['cafe_id', 'date'])]
class TipPool
{
    public const BY_HOURS = 'hours';
    public const EQUAL = 'equal';

    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Cafe $cafe;

    #[ORM\Column(type: Types::DATE_IMMUTABLE)]
    private \DateTimeImmutable $date;

    /** Montant total (millimes) */
    #[ORM\Column]
    private int $amount;

    #[ORM\Column(length: 10)]
    private string $method;

    #[ORM\Column(length: 120, nullable: true)]
    private ?string $note;

    /** @var list<array{employeeId: int, name: string, minutes: int, amount: int}> */
    #[ORM\Column(type: Types::JSON)]
    private array $shares;

    #[ORM\Column(length: 120, nullable: true)]
    private ?string $createdBy;

    /** Pourboires notés à la clôture de caisse */
    #[ORM\ManyToOne]
    #[ORM\JoinColumn(onDelete: 'CASCADE')]
    private ?CashClosure $closure = null;

    /** Donnés en espèces (cash) ou ajoutés à la paie (payslip) */
    #[ORM\Column(length: 10, options: ['default' => 'cash'])]
    private string $payout = 'cash';

    #[ORM\Column]
    private \DateTimeImmutable $createdAt;

    /** @param list<array{employeeId: int, name: string, minutes: int, amount: int}> $shares */
    public function __construct(Cafe $cafe, \DateTimeImmutable $date, int $amount, string $method, ?string $note, array $shares, ?string $createdBy)
    {
        $this->cafe = $cafe;
        $this->date = $date;
        $this->amount = $amount;
        $this->method = $method;
        $this->note = $note;
        $this->shares = $shares;
        $this->createdBy = null === $createdBy ? null : mb_substr($createdBy, 0, 120);
        $this->createdAt = new \DateTimeImmutable();
    }

    public function getId(): ?int { return $this->id; }
    public function getCafe(): Cafe { return $this->cafe; }
    public function getDate(): \DateTimeImmutable { return $this->date; }
    public function getAmount(): int { return $this->amount; }
    public function getMethod(): string { return $this->method; }
    public function getNote(): ?string { return $this->note; }
    /** @return list<array{employeeId: int, name: string, minutes: int, amount: int}> */
    public function getShares(): array { return $this->shares; }
    public function getCreatedBy(): ?string { return $this->createdBy; }
    public function getClosure(): ?CashClosure { return $this->closure; }
    public function getPayout(): string { return $this->payout; }

    public function setClosure(CashClosure $closure, string $payout): void
    {
        $this->closure = $closure;
        $this->payout = 'payslip' === $payout ? 'payslip' : 'cash';
    }
    public function getCreatedAt(): \DateTimeImmutable { return $this->createdAt; }
}
