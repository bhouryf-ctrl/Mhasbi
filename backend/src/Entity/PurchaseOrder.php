<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/**
 * Commande envoyée à un fournisseur, puis reçue : ce qui est commandé n'est plus « à commander ».
 */
#[ORM\Entity]
class PurchaseOrder
{
    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Cafe $cafe;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?Supplier $supplier;

    /** Facture de la livraison : la commande est reçue quand elle est validée. */
    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?Invoice $invoice = null;

    /** @var list<array{productId: int, product: string, unit: string, quantity: int, packs: float, designation: ?string, unitPrice: ?int}> quantity en unité de base */
    #[ORM\Column(type: 'json')]
    private array $lines;

    #[ORM\Column]
    private \DateTimeImmutable $sentAt;

    #[ORM\Column(nullable: true)]
    private ?\DateTimeImmutable $receivedAt = null;

    #[ORM\Column(nullable: true)]
    private ?\DateTimeImmutable $cancelledAt = null;

    /** @param list<array<string, mixed>> $lines */
    public function __construct(Cafe $cafe, ?Supplier $supplier, array $lines)
    {
        $this->cafe = $cafe;
        $this->supplier = $supplier;
        $this->lines = $lines;
        $this->sentAt = new \DateTimeImmutable();
    }

    public function getId(): ?int { return $this->id; }
    public function getSupplier(): ?Supplier { return $this->supplier; }
    public function getInvoice(): ?Invoice { return $this->invoice; }
    public function setInvoice(?Invoice $invoice): void { $this->invoice = $invoice; }
    public function getLines(): array { return $this->lines; }
    public function getSentAt(): \DateTimeImmutable { return $this->sentAt; }
    public function getReceivedAt(): ?\DateTimeImmutable { return $this->receivedAt; }
    public function setReceivedAt(?\DateTimeImmutable $at): void { $this->receivedAt = $at; }
    public function getCancelledAt(): ?\DateTimeImmutable { return $this->cancelledAt; }
    public function cancel(): void { $this->cancelledAt = new \DateTimeImmutable(); }
    public function isWaiting(): bool { return null === $this->receivedAt && null === $this->cancelledAt; }
}
