<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/**
 * Ticket de caisse : une vente saisie par le serveur à la caisse (mode de vente « Caisse »).
 * Les tickets payés du jour forment la vente du jour « Caisse » : le stock baisse par les recettes.
 */
#[ORM\Entity]
#[ORM\Index(name: 'register_ticket_day', columns: ['cafe_id', 'business_date'])]
#[ORM\UniqueConstraint(name: 'register_ticket_number', columns: ['cafe_id', 'ticket_number'])]
class RegisterTicket
{
    public const PAID = 'paid';
    public const CANCELLED = 'cancelled';

    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Cafe $cafe;

    /** Numéro de ticket : il se suit sans trou dans l'établissement */
    #[ORM\Column]
    private int $ticketNumber;

    #[ORM\Column(type: 'date_immutable')]
    private \DateTimeImmutable $businessDate;

    #[ORM\Column]
    private \DateTimeImmutable $createdAt;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?User $seller;

    /** Nom du serveur au moment de la vente */
    #[ORM\Column(length: 80)]
    private string $sellerName;

    /** Espèces (« cash ») ou carte (« card ») */
    #[ORM\Column(length: 4)]
    private string $paymentMethod;

    /** Trace du dernier changement de paiement après la vente (qui, quand, de quoi à quoi) */
    #[ORM\Column(length: 160, nullable: true)]
    private ?string $paymentChange = null;

    /** Total en millimes */
    #[ORM\Column]
    private int $total;

    /** Argent donné par le client en espèces (pour rendre la monnaie), en millimes */
    #[ORM\Column(nullable: true)]
    private ?int $received;

    /** @var list<array{articleId: ?int, label: string, quantity: int, unitPrice: int}> */
    #[ORM\Column(type: 'json')]
    private array $lines;

    #[ORM\Column(length: 10)]
    private string $status = self::PAID;

    #[ORM\Column(nullable: true)]
    private ?\DateTimeImmutable $cancelledAt = null;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?User $cancelledBy = null;

    #[ORM\Column(length: 200, nullable: true)]
    private ?string $reason = null;

    /** Vente du jour « Caisse » où ce ticket est compté */
    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?CashClosure $closure = null;

    /** @param list<array{articleId: ?int, label: string, quantity: int, unitPrice: int}> $lines */
    public function __construct(Cafe $cafe, int $ticketNumber, ?User $seller, array $lines, string $paymentMethod, ?int $received)
    {
        $this->cafe = $cafe;
        $this->ticketNumber = $ticketNumber;
        $this->seller = $seller;
        $this->sellerName = mb_substr($seller?->getDisplayName() ?? 'Caisse', 0, 80);
        $this->lines = $lines;
        $this->paymentMethod = $paymentMethod;
        $this->total = array_sum(array_map(static fn (array $l) => $l['quantity'] * $l['unitPrice'], $lines));
        $this->received = 'cash' === $paymentMethod ? $received : null;
        $this->createdAt = new \DateTimeImmutable();
        $this->businessDate = new \DateTimeImmutable('today');
    }

    public function getId(): ?int
    {
        return $this->id;
    }

    public function getCafe(): Cafe
    {
        return $this->cafe;
    }

    public function getTicketNumber(): int
    {
        return $this->ticketNumber;
    }

    public function getBusinessDate(): \DateTimeImmutable
    {
        return $this->businessDate;
    }

    public function getCreatedAt(): \DateTimeImmutable
    {
        return $this->createdAt;
    }

    public function getSeller(): ?User
    {
        return $this->seller;
    }

    public function getSellerName(): string
    {
        return $this->sellerName;
    }

    public function getPaymentMethod(): string
    {
        return $this->paymentMethod;
    }

    public function getPaymentChange(): ?string
    {
        return $this->paymentChange;
    }

    public function notePaymentChange(string $from, string $to, ?User $by): void
    {
        $label = static fn (string $m): string => 'card' === $m ? 'carte' : 'espèces';
        $this->paymentChange = mb_substr(sprintf('%s → %s par %s le %s', $label($from), $label($to), $by?->getDisplayName() ?? '?', (new \DateTimeImmutable())->format('d/m/Y H:i')), 0, 160);
    }

    public function setPaymentMethod(string $method): void
    {
        $this->paymentMethod = $method;
        if ('cash' !== $method) {
            $this->received = null;
        }
    }

    public function getTotal(): int
    {
        return $this->total;
    }

    public function getReceived(): ?int
    {
        return $this->received;
    }

    /** Monnaie à rendre, en millimes */
    public function getChange(): ?int
    {
        return null === $this->received ? null : max(0, $this->received - $this->total);
    }

    /** @return list<array{articleId: ?int, label: string, quantity: int, unitPrice: int}> */
    public function getLines(): array
    {
        return $this->lines;
    }

    public function getStatus(): string
    {
        return $this->status;
    }

    public function isPaid(): bool
    {
        return self::PAID === $this->status;
    }

    public function cancel(?User $by, ?string $reason): void
    {
        $this->status = self::CANCELLED;
        $this->cancelledAt = new \DateTimeImmutable();
        $this->cancelledBy = $by;
        $this->reason = null === $reason || '' === trim($reason) ? null : mb_substr(trim($reason), 0, 200);
    }

    public function getCancelledAt(): ?\DateTimeImmutable
    {
        return $this->cancelledAt;
    }

    public function getCancelledBy(): ?User
    {
        return $this->cancelledBy;
    }

    public function getReason(): ?string
    {
        return $this->reason;
    }

    public function getClosure(): ?CashClosure
    {
        return $this->closure;
    }

    public function setClosure(?CashClosure $closure): void
    {
        $this->closure = $closure;
    }
}
