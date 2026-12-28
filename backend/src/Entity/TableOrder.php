<?php

namespace App\Entity;

use App\Enum\OrderStatus;
use App\Repository\TableOrderRepository;
use Doctrine\Common\Collections\ArrayCollection;
use Doctrine\Common\Collections\Collection;
use Doctrine\ORM\Mapping as ORM;

/**
 * Commande passée par un client depuis le QR code de sa table, ou prise par l'équipe : à table, à emporter ou à livrer.
 * Validée par le gérant ou un employé autorisé : ticket numéroté, vente du jour et sortie de stock.
 */
#[ORM\Entity(repositoryClass: TableOrderRepository::class)]
#[ORM\Index(name: 'table_order_status', columns: ['cafe_id', 'status'])]
#[ORM\UniqueConstraint(name: 'table_order_ticket', columns: ['cafe_id', 'ticket_number'])]
#[ORM\UniqueConstraint(name: 'table_order_client_ref', columns: ['cafe_id', 'client_ref'])]
class TableOrder
{
    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Cafe $cafe;

    public const TAKEAWAY = 'takeaway';
    public const DELIVERY = 'delivery';

    /** Table de la commande ; vide : à emporter ou à livrer */
    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'CASCADE')]
    private ?DiningTable $diningTable;

    /** À emporter (TAKEAWAY) ou à livrer (DELIVERY) ; vide : servie à table */
    #[ORM\Column(length: 10, nullable: true)]
    private ?string $away = null;

    #[ORM\Column(length: 80, nullable: true)]
    private ?string $customerName = null;

    /** Chiffres seulement, avec l'indicatif s'il est donné */
    #[ORM\Column(length: 20, nullable: true)]
    private ?string $customerPhone = null;

    #[ORM\Column(length: 200, nullable: true)]
    private ?string $address = null;

    /** Heure demandée par le client ; vide : dès que possible */
    #[ORM\Column(nullable: true)]
    private ?\DateTimeImmutable $wantedAt = null;

    /** Partie avec le livreur */
    #[ORM\Column(nullable: true)]
    private ?\DateTimeImmutable $departedAt = null;

    #[ORM\Column(length: 60, nullable: true)]
    private ?string $courier = null;

    /** Nom de la table au moment de la commande */
    #[ORM\Column(length: 40)]
    private string $tableName;

    /** Jeton de suivi donné au client : il voit l'état de sa commande, et seulement la sienne */
    #[ORM\Column(length: 32, unique: true)]
    private string $trackingToken;

    #[ORM\Column(length: 12, enumType: OrderStatus::class)]
    private OrderStatus $status = OrderStatus::Pending;

    #[ORM\Column(length: 200, nullable: true)]
    private ?string $note;

    /** @var Collection<int, OrderLine> */
    #[ORM\OneToMany(targetEntity: OrderLine::class, mappedBy: 'order', cascade: ['persist'], orphanRemoval: true)]
    #[ORM\OrderBy(['id' => 'ASC'])]
    private Collection $lines;

    #[ORM\Column]
    private \DateTimeImmutable $createdAt;

    /** Numéro de ticket, donné à la validation : il se suit sans trou dans l'établissement */
    #[ORM\Column(nullable: true)]
    private ?int $ticketNumber = null;

    #[ORM\Column(nullable: true)]
    private ?\DateTimeImmutable $validatedAt = null;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?User $validatedBy = null;

    #[ORM\Column(nullable: true)]
    private ?\DateTimeImmutable $servedAt = null;

    #[ORM\Column(nullable: true)]
    private ?\DateTimeImmutable $closedAt = null;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?User $closedBy = null;

    /** Motif du refus ou de l'annulation, montré au client */
    #[ORM\Column(length: 200, nullable: true)]
    private ?string $reason = null;

    /** Vente enregistrée à la validation : la clôture « Commandes à table » du jour, partagée par les commandes du jour */
    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?CashClosure $closure = null;

    /** Payée en espèces (« cash ») ou par carte (« card ») ; espèces tant que rien n'est indiqué */
    #[ORM\Column(length: 6, nullable: true)]
    private ?string $paymentMethod = null;

    /** Historique des changements de paiement après la vente, une ligne par changement (qui, quand, de quoi à quoi) */
    #[ORM\Column(type: 'text', nullable: true)]
    private ?string $paymentChange = null;

    /** Changements faits à la validation (article épuisé, quantité baissée), montrés au client
     * @var list<string> */
    #[ORM\Column(type: 'json')]
    private array $adjustments = [];

    /** Addition réglée (toutes les commandes de la table, d'un coup) */
    #[ORM\Column(nullable: true)]
    private ?\DateTimeImmutable $paidAt = null;

    /** Addition partagée : la part de cette commande payée par chaque moyen
     * @var list<array{method: string, amount: int}>|null */
    #[ORM\Column(type: 'json', nullable: true)]
    private ?array $payments = null;

    /** Prise par le serveur (et non envoyée par le client depuis le QR code) */
    #[ORM\ManyToOne]
    #[ORM\JoinColumn(onDelete: 'SET NULL')]
    private ?User $takenBy = null;

    /** Serveur de la table au moment de la vente : la réaffecter ensuite ne change pas les ventes passées */
    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?Employee $server = null;

    /** Son nom à ce moment-là */
    #[ORM\Column(length: 80, nullable: true)]
    private ?string $serverName = null;

    /** Remise partenaire demandée sur la carte en ligne : code, téléphone ou carte membre */
    #[ORM\Column(length: 30, nullable: true)]
    private ?string $partnerIdentifier = null;

    /** Convention facturée au mois : le client ne paie rien, le partenaire reçoit la facture */
    #[ORM\Column(options: ['default' => false])]
    private bool $partnerBilled = false;

    /** Référence donnée par le téléphone (serveur ou client) : un double envoi (réseau lent) ne fait qu'une commande */
    #[ORM\Column(length: 40, nullable: true)]
    private ?string $clientRef = null;

    /** Référence de l'encaissement donnée par le téléphone : le même envoi reçu deux fois n'encaisse qu'une fois */
    #[ORM\Column(length: 40, nullable: true)]
    private ?string $payRef = null;

    /** Tablée : les commandes prises pour les mêmes clients, de leur arrivée à la fin de leur addition */
    #[ORM\Column(length: 16, nullable: true)]
    private ?string $sitting = null;

    /** Clients de la tablée, notés sur une seule de ses commandes ; deux tablées réunies s'additionnent */
    #[ORM\Column(type: 'smallint', nullable: true)]
    private ?int $guests = null;

    /** Plats sortis d'une autre commande pour être réglés à part */
    #[ORM\Column(options: ['default' => false])]
    private bool $splitOff = false;

    public function getPayRef(): ?string { return $this->payRef; }
    public function setPayRef(?string $ref): void { $this->payRef = $ref; }
    public function setCreatedAt(\DateTimeImmutable $at): void { $this->createdAt = $at; }
    public function getSitting(): ?string { return $this->sitting; }
    public function setSitting(string $sitting): void { $this->sitting = $sitting; }
    public function getGuests(): ?int { return $this->guests; }
    public function setGuests(?int $guests): void { $this->guests = $guests; }

    /**
     * Sort des plats dans une nouvelle commande, avec son propre ticket : même vente du jour, même serveur, mêmes heures.
     *
     * @param array<int, int> $quantities ligne => quantité à sortir ; il doit rester au moins un plat ici
     */
    public function splitOff(array $quantities, int $ticketNumber): self
    {
        $part = new self($this->diningTable ?? $this->cafe, $this->note);
        $part->status = $this->status;
        $part->createdAt = $this->createdAt;
        $part->ticketNumber = $ticketNumber;
        $part->validatedAt = $this->validatedAt;
        $part->validatedBy = $this->validatedBy;
        $part->servedAt = $this->servedAt;
        $part->closure = $this->closure;
        $part->takenBy = $this->takenBy;
        $part->server = $this->server;
        $part->serverName = $this->serverName;
        $part->sitting = $this->sitting;
        $part->splitOff = true;
        foreach ($this->lines->toArray() as $line) {
            $quantity = $quantities[$line->getId()] ?? 0;
            if ($quantity <= 0) {
                continue;
            }
            $part->addLine($line->copy($quantity));
            $quantity >= $line->getQuantity() ? $this->removeLine($line) : $line->setQuantity($line->getQuantity() - $quantity);
        }

        return $part;
    }

    public function getClientRef(): ?string
    {
        return $this->clientRef;
    }

    public function setClientRef(?string $ref): static
    {
        $this->clientRef = $ref;

        return $this;
    }

    /** @param DiningTable|Cafe $place la table, ou l'établissement pour une commande sans table */
    public function __construct(DiningTable|Cafe $place, ?string $note = null)
    {
        $this->cafe = $place instanceof Cafe ? $place : $place->getCafe();
        $this->diningTable = $place instanceof Cafe ? null : $place;
        $this->tableName = $this->diningTable?->getDisplayName() ?? '';
        $this->note = null === $note || '' === trim($note) ? null : trim($note);
        $this->trackingToken = bin2hex(random_bytes(16));
        $this->lines = new ArrayCollection();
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

    /** null : commande à emporter ou à livrer */
    public function getDiningTable(): ?DiningTable
    {
        return $this->diningTable;
    }

    public function sendAway(string $away, ?string $name, ?string $phone, ?string $address, ?\DateTimeImmutable $wantedAt): void
    {
        $this->away = $away;
        $this->customerName = $name;
        $this->customerPhone = $phone;
        $this->address = $address;
        $this->wantedAt = $wantedAt;
        $this->nameAway();
    }

    /** « À livrer · Amira », lisible partout où une table s'écrit ; sans nom, le numéro du ticket */
    private function nameAway(): void
    {
        $this->tableName = mb_substr(implode(' · ', array_filter([
            self::DELIVERY === $this->away ? 'À livrer' : 'À emporter',
            $this->customerName ?? (null === $this->ticketNumber ? null : 'n° '.$this->ticketNumber),
        ])), 0, 40);
    }

    public function getAway(): ?string { return $this->away; }
    public function isDelivery(): bool { return self::DELIVERY === $this->away; }
    public function getCustomerName(): ?string { return $this->customerName; }
    public function getCustomerPhone(): ?string { return $this->customerPhone; }
    public function getAddress(): ?string { return $this->address; }
    public function getWantedAt(): ?\DateTimeImmutable { return $this->wantedAt; }
    public function getDepartedAt(): ?\DateTimeImmutable { return $this->departedAt; }
    public function getCourier(): ?string { return $this->courier; }

    /** Partie avec ce livreur ; null : elle n'est pas partie */
    public function depart(?string $courier): void
    {
        $this->courier = $courier;
        $this->departedAt = null === $courier ? null : ($this->departedAt ?? new \DateTimeImmutable());
    }

    /** La préparation commence à compter : à l'acceptation, ou à l'heure demandée si elle est plus tard */
    public function getDueFrom(): ?\DateTimeImmutable
    {
        return null === $this->validatedAt ? null : max($this->validatedAt, $this->wantedAt ?? $this->validatedAt);
    }

    /** Clients installés à une autre table : la commande et son addition les suivent ; une vente déjà faite garde son serveur */
    public function moveTo(DiningTable $table): void
    {
        $this->diningTable = $table;
        $this->tableName = $table->getDisplayName();
    }

    public function getTableName(): string
    {
        return $this->tableName;
    }

    public function getTrackingToken(): string
    {
        return $this->trackingToken;
    }

    public function getStatus(): OrderStatus
    {
        return $this->status;
    }

    public function getNote(): ?string
    {
        return $this->note;
    }

    /** @return Collection<int, OrderLine> */
    public function getLines(): Collection
    {
        return $this->lines;
    }

    public function addLine(OrderLine $line): static
    {
        $line->attachTo($this);
        $this->lines->add($line);

        return $this;
    }

    /** Une pièce de cette ligne devient offerte, sur sa propre ligne si le client en a pris plusieurs. */
    public function offerOne(OrderLine $line): void
    {
        if ($line->getQuantity() > 1) {
            $line->setQuantity($line->getQuantity() - 1);
            $this->addLine($line = $line->copy(1));
        }
        $line->offer();
    }

    public function removeLine(OrderLine $line): static
    {
        $this->lines->removeElement($line);

        return $this;
    }

    public function getTotal(): int
    {
        $total = 0;
        foreach ($this->lines as $line) {
            $total += $line->getAmount();
        }

        return $total;
    }

    /** Remise partenaire de la commande */
    public function getDiscount(): int
    {
        $discount = 0;
        foreach ($this->lines as $line) {
            $discount += $line->getDiscount();
        }

        return $discount;
    }

    /** Montant de la vente, remise partenaire retirée */
    public function getNet(): int
    {
        return $this->getTotal() - $this->getDiscount();
    }

    /** Ce que la table doit payer : rien si le partenaire est facturé au mois */
    public function getDue(): int
    {
        return $this->partnerBilled ? 0 : $this->getNet();
    }

    public function isPartnerBilled(): bool
    {
        return $this->partnerBilled;
    }

    /** @param list<int> $discounts remise de chaque ligne, dans l'ordre ; vide : aucune remise */
    public function setPartnerDiscount(array $discounts, bool $billed): void
    {
        foreach (array_values($this->lines->toArray()) as $i => $line) {
            $line->setDiscount($discounts[$i] ?? 0);
        }
        $this->partnerBilled = $billed && [] !== $discounts;
    }

    public function getCreatedAt(): \DateTimeImmutable
    {
        return $this->createdAt;
    }

    public function getTicketNumber(): ?int
    {
        return $this->ticketNumber;
    }

    public function getValidatedAt(): ?\DateTimeImmutable
    {
        return $this->validatedAt;
    }

    public function getValidatedBy(): ?User
    {
        return $this->validatedBy;
    }

    public function getServedAt(): ?\DateTimeImmutable
    {
        return $this->servedAt;
    }

    public function getClosedAt(): ?\DateTimeImmutable
    {
        return $this->closedAt;
    }

    public function getClosedBy(): ?User
    {
        return $this->closedBy;
    }

    public function getReason(): ?string
    {
        return $this->reason;
    }

    public function getClosure(): ?CashClosure
    {
        return $this->closure;
    }

    public function markValidated(int $ticketNumber, ?User $by, CashClosure $closure): void
    {
        $this->status = OrderStatus::Validated;
        $this->ticketNumber = $ticketNumber;
        $this->validatedAt = new \DateTimeImmutable();
        $this->validatedBy = $by;
        $this->closure = $closure;
        $this->server = $this->diningTable?->getServer();
        $this->serverName = $this->server?->getName();
        if (null !== $this->away) {
            $this->nameAway();
        }
    }

    /** Serveur à qui la vente est comptée ; avant la validation, celui de la table */
    public function getServerName(): ?string
    {
        return OrderStatus::Pending === $this->status ? $this->diningTable?->getServer()?->getName() : $this->serverName;
    }

    public function markServed(?string $paymentMethod = null): void
    {
        $this->status = OrderStatus::Served;
        $this->servedAt ??= new \DateTimeImmutable();
        if (null !== $paymentMethod) {
            $this->paymentMethod = $paymentMethod;
        }
    }

    /** Réglée : la vente est finie, même si la commande n'est pas encore portée à table. */
    public function markSettled(): void
    {
        $this->status = OrderStatus::Served;
    }

    /** Portée à table (ou retour en arrière), réglée ou non. */
    public function setDelivered(bool $delivered): void
    {
        $this->servedAt = $delivered ? ($this->servedAt ?? new \DateTimeImmutable()) : null;
    }

    public function getPaymentMethod(): string
    {
        return $this->paymentMethod ?? 'cash';
    }

    /** Le dernier changement de paiement */
    public function getPaymentChange(): ?string
    {
        $all = $this->getPaymentChanges();

        return [] === $all ? null : $all[\count($all) - 1];
    }

    public function notePaymentChange(string $from, string $to, ?User $by): void
    {
        $label = static fn (string $m): string => RegisterTicket::LABELS[$m] ?? $m;
        $line = mb_substr(sprintf('%s → %s par %s le %s', $label($from), $label($to), $by?->getDisplayName() ?? '?', (new \DateTimeImmutable())->format('d/m/Y H:i')), 0, 160);
        $this->paymentChange = null === $this->paymentChange || '' === $this->paymentChange ? $line : $this->paymentChange."\n".$line;
    }

    /** @return list<string> tous les changements, du plus ancien au plus récent */
    public function getPaymentChanges(): array
    {
        return null === $this->paymentChange || '' === $this->paymentChange ? [] : explode("\n", $this->paymentChange);
    }

    public function setPaymentMethod(string $paymentMethod): void
    {
        $this->paymentMethod = $paymentMethod;
        $this->payments = null;
    }

    /** @return list<string> */
    public function getAdjustments(): array
    {
        return $this->adjustments;
    }

    public function addAdjustment(string $text): void
    {
        $this->adjustments[] = $text;
    }

    public function markRejected(?string $reason, ?User $by): void
    {
        $this->close(OrderStatus::Rejected, $reason, $by);
    }

    /** Pas validée à temps : le client doit appeler le serveur */
    public function markExpired(): void
    {
        $this->close(OrderStatus::Expired, 'Pas validée dans les 15 minutes : appelez le serveur.', null);
    }

    /** Annulée après validation : la vente est retirée, le numéro de ticket reste (ticket d'annulation) */
    public function markCancelled(?string $reason, ?User $by): void
    {
        $this->close(OrderStatus::Cancelled, $reason, $by);
        $this->closure = null;
    }

    private function close(OrderStatus $status, ?string $reason, ?User $by): void
    {
        $this->status = $status;
        $this->reason = null === $reason || '' === trim($reason) ? null : trim($reason);
        $this->closedAt = new \DateTimeImmutable();
        $this->closedBy = $by;
    }

    public function getPaidAt(): ?\DateTimeImmutable
    {
        return $this->paidAt;
    }

    /** @return list<array{method: string, amount: int}>|null */
    public function getPayments(): ?array
    {
        return $this->payments;
    }

    /**
     * Addition réglée : un seul moyen, ou la part de chaque moyen (addition partagée).
     *
     * @param list<array{method: string, amount: int}> $payments
     */
    public function markPaid(array $payments): void
    {
        $this->paidAt = new \DateTimeImmutable();
        $methods = array_values(array_unique(array_column($payments, 'method')));
        $this->paymentMethod = 1 === \count($methods) ? $methods[0] : $this->biggest($payments);
        $this->payments = \count($methods) > 1 ? $payments : null;
    }

    /** @param list<array{method: string, amount: int}> $payments */
    private function biggest(array $payments): string
    {
        usort($payments, static fn ($a, $b) => $b['amount'] <=> $a['amount']);

        return $payments[0]['method'] ?? 'cash';
    }

    /** Ce que la vente du jour compte par moyen de paiement pour cette commande */
    public function amountsByMethod(): array
    {
        if (null === $this->payments) {
            return [$this->getPaymentMethod() => $this->getDue()];
        }
        $out = [];
        foreach ($this->payments as $p) {
            $out[$p['method']] = ($out[$p['method']] ?? 0) + $p['amount'];
        }

        return $out;
    }

    public function getTakenBy(): ?User
    {
        return $this->takenBy;
    }

    public function setTakenBy(?User $user): void
    {
        $this->takenBy = $user;
    }

    public function getPartnerIdentifier(): ?string { return $this->partnerIdentifier; }
    public function setPartnerIdentifier(?string $v): static { $this->partnerIdentifier = $v; return $this; }
}
