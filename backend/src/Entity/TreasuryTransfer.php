<?php

namespace App\Entity;

use App\Enum\TreasuryAccount;
use App\Repository\TreasuryTransferRepository;
use Doctrine\ORM\Mapping as ORM;

/**
 * Mouvement de trésorerie hors ventes et achats : dépôt des espèces à la banque, retrait,
 * apport ou prélèvement du gérant, frais bancaires. Un compte absent signifie « extérieur ».
 */
#[ORM\Entity(repositoryClass: TreasuryTransferRepository::class)]
class TreasuryTransfer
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

    #[ORM\Column(length: 10, nullable: true, enumType: TreasuryAccount::class)]
    private ?TreasuryAccount $fromAccount;

    #[ORM\Column(length: 10, nullable: true, enumType: TreasuryAccount::class)]
    private ?TreasuryAccount $toAccount;

    /** Montant positif en millimes. */
    #[ORM\Column]
    private int $amount;

    #[ORM\Column(length: 160)]
    private string $label;

    public function __construct(Cafe $cafe, \DateTimeImmutable $date, ?TreasuryAccount $from, ?TreasuryAccount $to, int $amount, string $label)
    {
        if (null === $from && null === $to) {
            throw new \InvalidArgumentException('Un mouvement doit toucher la caisse ou la banque.');
        }
        if ($from === $to) {
            throw new \InvalidArgumentException('Les comptes de départ et d\'arrivée doivent être différents.');
        }
        if ($amount <= 0) {
            throw new \InvalidArgumentException('Le montant doit être positif.');
        }
        $this->cafe = $cafe;
        $this->date = $date;
        $this->fromAccount = $from;
        $this->toAccount = $to;
        $this->amount = $amount;
        $this->label = $label;
    }

    public function getId(): ?int
    {
        return $this->id;
    }

    public function getDate(): \DateTimeImmutable
    {
        return $this->date;
    }

    public function getFromAccount(): ?TreasuryAccount
    {
        return $this->fromAccount;
    }

    public function getToAccount(): ?TreasuryAccount
    {
        return $this->toAccount;
    }

    public function getAmount(): int
    {
        return $this->amount;
    }

    public function getLabel(): string
    {
        return $this->label;
    }

    /** Effet signé sur un compte. */
    public function effectOn(TreasuryAccount $account): int
    {
        return ($this->toAccount === $account ? $this->amount : 0) - ($this->fromAccount === $account ? $this->amount : 0);
    }
}
