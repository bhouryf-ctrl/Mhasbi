<?php

namespace App\Entity;

use App\Enum\PaymentMethod;
use Doctrine\ORM\Mapping as ORM;

/**
 * Suivi du règlement d'une dette fournisseur : échéance, date et mode de paiement.
 * Partagé par les factures scannées et les charges saisies.
 */
trait Payable
{
    #[ORM\Column(type: 'date_immutable', nullable: true)]
    private ?\DateTimeImmutable $dueDate = null;

    #[ORM\Column(type: 'date_immutable', nullable: true)]
    private ?\DateTimeImmutable $paidOn = null;

    #[ORM\Column(length: 20, nullable: true, enumType: PaymentMethod::class)]
    private ?PaymentMethod $paymentMethod = null;

    /** Tiroir compté dont ce paiement en espèces est sorti ; null : payé autrement, ou après le comptage */
    #[ORM\ManyToOne(targetEntity: CashClosure::class)]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?CashClosure $drawer = null;

    public function getDrawer(): ?CashClosure
    {
        return $this->drawer;
    }

    public function setDrawer(?CashClosure $drawer): static
    {
        $this->drawer = $drawer;

        return $this;
    }

    public function getDueDate(): ?\DateTimeImmutable
    {
        return $this->dueDate;
    }

    public function setDueDate(?\DateTimeImmutable $dueDate): static
    {
        $this->dueDate = $dueDate;

        return $this;
    }

    public function getPaidOn(): ?\DateTimeImmutable
    {
        return $this->paidOn;
    }

    public function getPaymentMethod(): ?PaymentMethod
    {
        return $this->paymentMethod;
    }

    public function isPaid(): bool
    {
        return null !== $this->paidOn;
    }

    public function markPaid(\DateTimeImmutable $paidOn, PaymentMethod $method): static
    {
        $this->paidOn = $paidOn;
        $this->paymentMethod = $method;

        return $this;
    }

    public function markUnpaid(): static
    {
        $this->paidOn = null;
        $this->paymentMethod = null;

        return $this;
    }
}
