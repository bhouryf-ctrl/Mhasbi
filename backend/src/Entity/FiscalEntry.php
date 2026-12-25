<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/**
 * Une ligne du journal de caisse. Elle ne change jamais : pas de setter ici, et la base refuse UPDATE et DELETE.
 * Son empreinte couvre son contenu et l'empreinte de la ligne d'avant.
 */
#[ORM\Entity(readOnly: true)]
#[ORM\UniqueConstraint(name: 'fiscal_entry_seq', columns: ['cafe_id', 'seq'])]
#[ORM\Index(name: 'fiscal_entry_document', columns: ['cafe_id', 'document'])]
class FiscalEntry
{
    public const SALE = 'sale';
    public const CANCEL = 'cancel';
    public const PAYMENT = 'payment_change';
    public const REPAYMENT = 'repayment';
    public const ORDER = 'order';
    public const ORDER_CHANGE = 'order_change';
    public const ORDER_CANCEL = 'order_cancel';
    public const CLOSING = 'closing';
    public const RESET = 'reset';

    public const LABELS = [
        self::SALE => 'Vente', self::CANCEL => 'Annulation', self::PAYMENT => 'Paiement corrigé', self::REPAYMENT => 'Crédit remboursé',
        self::ORDER => 'Commande acceptée', self::ORDER_CHANGE => 'Commande corrigée', self::ORDER_CANCEL => 'Commande annulée avant paiement',
        self::CLOSING => 'Clôture Z', self::RESET => 'Remise à zéro',
    ];

    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Cafe $cafe;

    #[ORM\Column]
    private int $seq;

    #[ORM\Column]
    private \DateTimeImmutable $createdAt;

    #[ORM\Column(type: 'date_immutable')]
    private \DateTimeImmutable $businessDate;

    #[ORM\Column(length: 20)]
    private string $type;

    /** Ticket concerné : « C-000012 » (caisse) ou « T-000034 » (table) ; « Z-5 » pour une clôture */
    #[ORM\Column(length: 20, nullable: true)]
    private ?string $document;

    #[ORM\Column]
    private int $amount;

    /** JSON gardé tel quel : c'est ce texte exact que l'empreinte couvre */
    #[ORM\Column(type: 'text')]
    private string $payload;

    #[ORM\Column(length: 64)]
    private string $previousHash;

    #[ORM\Column(length: 64)]
    private string $hash;

    public function __construct(Cafe $cafe, int $seq, string $type, ?string $document, int $amount, array $payload, string $previousHash)
    {
        $this->cafe = $cafe;
        $this->seq = $seq;
        $this->createdAt = new \DateTimeImmutable();
        $this->businessDate = $cafe->businessDay();
        $this->type = $type;
        $this->document = $document;
        $this->amount = $amount;
        $this->payload = json_encode($payload, \JSON_UNESCAPED_UNICODE | \JSON_UNESCAPED_SLASHES | \JSON_THROW_ON_ERROR);
        $this->previousHash = $previousHash;
        $this->hash = self::fingerprint($previousHash, (int) $cafe->getId(), $seq, $this->createdAt->format('Y-m-d H:i:s'), $this->businessDate->format('Y-m-d'), $type, $document, $amount, $this->payload);
    }

    public static function fingerprint(string $previous, int $cafe, int $seq, string $at, string $day, string $type, ?string $document, int $amount, string $payload): string
    {
        return hash('sha256', implode("\n", [$previous, $cafe, $seq, $at, $day, $type, $document ?? '', $amount, $payload]));
    }

    public function getSeq(): int
    {
        return $this->seq;
    }

    public function getCreatedAt(): \DateTimeImmutable
    {
        return $this->createdAt;
    }

    public function getBusinessDate(): \DateTimeImmutable
    {
        return $this->businessDate;
    }

    public function getType(): string
    {
        return $this->type;
    }

    public function getDocument(): ?string
    {
        return $this->document;
    }

    public function getAmount(): int
    {
        return $this->amount;
    }

    /** @return array<string, mixed> */
    public function getPayload(): array
    {
        return json_decode($this->payload, true, 32, \JSON_THROW_ON_ERROR);
    }

    public function getHash(): string
    {
        return $this->hash;
    }
}
