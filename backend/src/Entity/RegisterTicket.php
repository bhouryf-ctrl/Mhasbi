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
#[ORM\UniqueConstraint(name: 'register_ticket_client_ref', columns: ['cafe_id', 'client_ref'])]
class RegisterTicket
{
    public const PAID = 'paid';
    public const CANCELLED = 'cancelled';

    /** Espèces, carte, D17 (paiement mobile de La Poste) ou crédit client (« kredi ») */
    public const METHODS = ['cash', 'card', 'd17', 'credit'];
    public const LABELS = ['cash' => 'espèces', 'card' => 'carte', 'd17' => 'D17', 'credit' => 'crédit'];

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

    /** cash, card, d17 ou credit */
    #[ORM\Column(length: 6)]
    private string $paymentMethod;

    /** Client à crédit, quand le ticket est payé plus tard */
    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'RESTRICT')]
    private ?CustomerAccount $customer = null;

    /** Acompte ou solde d'une commande de gâteau */
    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?CakeOrder $cakeOrder = null;

    /** Référence donnée par l'appareil : une vente envoyée deux fois (réseau coupé) ne fait qu'un ticket */
    #[ORM\Column(length: 40, nullable: true)]
    private ?string $clientRef = null;

    /** Historique des changements de paiement après la vente, une ligne par changement (qui, quand, de quoi à quoi) */
    #[ORM\Column(type: 'text', nullable: true)]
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

    /**
     * Passé au bar ou en cuisine : heure d'envoi et plats à préparer (Service\Register\TillPreparation) ; null : pas envoyé.
     *
     * @var ?array{at: string, lines: list<array<string, mixed>>}
     */
    #[ORM\Column(type: 'json', nullable: true)]
    private ?array $preparation = null;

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

    /** Le dernier changement de paiement */
    public function getPaymentChange(): ?string
    {
        $all = $this->getPaymentChanges();

        return [] === $all ? null : $all[\count($all) - 1];
    }

    public function notePaymentChange(string $from, string $to, ?User $by): void
    {
        $label = static fn (string $m): string => self::LABELS[$m] ?? $m;
        $line = mb_substr(sprintf('%s → %s par %s le %s', $label($from), $label($to), $by?->getDisplayName() ?? '?', (new \DateTimeImmutable())->format('d/m/Y H:i')), 0, 160);
        $this->paymentChange = null === $this->paymentChange || '' === $this->paymentChange ? $line : $this->paymentChange."\n".$line;
    }

    /** @return list<string> tous les changements, du plus ancien au plus récent */
    public function getPaymentChanges(): array
    {
        return null === $this->paymentChange || '' === $this->paymentChange ? [] : explode("\n", $this->paymentChange);
    }

    public function setPaymentMethod(string $method): void
    {
        $this->paymentMethod = $method;
        if ('cash' !== $method) {
            $this->received = null;
        }
    }

    public function getCustomer(): ?CustomerAccount
    {
        return $this->customer;
    }

    public function setCustomer(?CustomerAccount $customer): void
    {
        $this->customer = $customer;
    }

    public function getCakeOrder(): ?CakeOrder
    {
        return $this->cakeOrder;
    }

    public function setCakeOrder(?CakeOrder $order): void
    {
        $this->cakeOrder = $order;
    }

    public function getClientRef(): ?string
    {
        return $this->clientRef;
    }

    public function setClientRef(?string $ref): void
    {
        $this->clientRef = $ref;
    }

    /** Ticket vendu un autre jour que celui de sa saisie (fin de journée après minuit) */
    public function setBusinessDate(\DateTimeImmutable $day): void
    {
        $this->businessDate = $day;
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

    /** @return ?array{at: string, lines: list<array<string, mixed>>} */
    public function getPreparation(): ?array
    {
        return $this->preparation;
    }

    /** @param array{at: string, lines: list<array<string, mixed>>} $preparation */
    public function setPreparation(array $preparation): void
    {
        $this->preparation = $preparation;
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
