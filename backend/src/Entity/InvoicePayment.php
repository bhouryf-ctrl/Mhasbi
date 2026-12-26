<?php

namespace App\Entity;

use App\Enum\PaymentMethod;
use Doctrine\ORM\Mapping as ORM;

/**
 * Paiement d'une facture fournisseur, en une ou plusieurs fois. Montant en millimes.
 */
#[ORM\Entity]
class InvoicePayment
{
    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\ManyToOne(inversedBy: 'payments')]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Invoice $invoice;

    #[ORM\Column]
    private int $amount;

    #[ORM\Column(type: 'date_immutable')]
    private \DateTimeImmutable $paidOn;

    #[ORM\Column(length: 20, enumType: PaymentMethod::class)]
    private PaymentMethod $method;

    /** Espèces prises dans le tiroir : une sortie de caisse du jour. */
    #[ORM\Column(options: ['default' => false])]
    private bool $fromDrawer;

    /** Vente sur laquelle le tiroir a été compté : cette sortie en est déduite (DayOuts). Null tant que le tiroir n'est pas compté. */
    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?CashClosure $closure = null;

    #[ORM\Column]
    private \DateTimeImmutable $createdAt;

    public function __construct(Invoice $invoice, int $amount, \DateTimeImmutable $paidOn, PaymentMethod $method, bool $fromDrawer = false)
    {
        $this->invoice = $invoice;
        $this->amount = $amount;
        $this->paidOn = $paidOn;
        $this->method = $method;
        $this->fromDrawer = $fromDrawer;
        $this->createdAt = new \DateTimeImmutable();
    }

    public function getId(): ?int { return $this->id; }
    public function getInvoice(): Invoice { return $this->invoice; }
    public function getAmount(): int { return $this->amount; }
    public function getPaidOn(): \DateTimeImmutable { return $this->paidOn; }
    public function getMethod(): PaymentMethod { return $this->method; }
    public function isFromDrawer(): bool { return $this->fromDrawer; }
    public function getDrawer(): ?CashClosure { return $this->closure; }
    public function setDrawer(?CashClosure $closure): void { $this->closure = $closure; }
}
