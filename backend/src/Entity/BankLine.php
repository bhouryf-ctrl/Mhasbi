<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/**
 * Une ligne du relevé de la banque, à rapprocher (« pointer ») des mouvements que Mhasbi connaît déjà.
 */
#[ORM\Entity]
#[ORM\Index(name: 'bank_line_day', columns: ['cafe_id', 'date'])]
#[ORM\UniqueConstraint(name: 'bank_line_once', columns: ['cafe_id', 'fingerprint'])]
class BankLine
{
    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Cafe $cafe;

    #[ORM\Column(type: 'date_immutable')]
    private \DateTimeImmutable $date;

    #[ORM\Column(length: 200)]
    private string $label;

    /** En millimes : positif, l'argent entre ; négatif, il sort */
    #[ORM\Column]
    private int $amount;

    /** Solde écrit sur le relevé après cette ligne, quand le fichier le donne */
    #[ORM\Column(nullable: true)]
    private ?int $balance;

    /** Empreinte de la ligne : un relevé envoyé deux fois ne compte qu'une fois */
    #[ORM\Column(length: 40)]
    private string $fingerprint;

    /** @var list<string> clés des mouvements de Mhasbi pointés avec cette ligne (« invoice:12 », « closure:8 »…) */
    #[ORM\Column]
    private array $matches = [];

    /** Charge créée au pointage : commission sur les cartes, ou frais notés depuis cette ligne */
    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?Expense $feeExpense = null;

    /** Ligne vue par le gérant, sans mouvement à chercher dans Mhasbi */
    #[ORM\Column(options: ['default' => false])]
    private bool $ignored = false;

    #[ORM\Column]
    private \DateTimeImmutable $createdAt;

    public function __construct(Cafe $cafe, \DateTimeImmutable $date, string $label, int $amount, ?int $balance, string $fingerprint)
    {
        $this->cafe = $cafe;
        $this->date = $date;
        $this->label = mb_substr($label, 0, 200);
        $this->amount = $amount;
        $this->balance = $balance;
        $this->fingerprint = $fingerprint;
        $this->createdAt = new \DateTimeImmutable();
    }

    public function getId(): ?int
    {
        return $this->id;
    }

    public function getCafe(): Cafe
    {
        return $this->cafe;
    }

    public function getDate(): \DateTimeImmutable
    {
        return $this->date;
    }

    public function getLabel(): string
    {
        return $this->label;
    }

    public function getAmount(): int
    {
        return $this->amount;
    }

    public function getBalance(): ?int
    {
        return $this->balance;
    }

    /** @return list<string> */
    public function getMatches(): array
    {
        return $this->matches;
    }

    /** @param list<string> $keys */
    public function match(array $keys, ?Expense $fee = null): void
    {
        $this->matches = array_values(array_unique($keys));
        $this->feeExpense = $fee;
        $this->ignored = false;
    }

    public function unmatch(): void
    {
        $this->matches = [];
        $this->feeExpense = null;
        $this->ignored = false;
    }

    public function getFeeExpense(): ?Expense
    {
        return $this->feeExpense;
    }

    public function isIgnored(): bool
    {
        return $this->ignored;
    }

    public function ignore(): void
    {
        $this->matches = [];
        $this->ignored = true;
    }
}
