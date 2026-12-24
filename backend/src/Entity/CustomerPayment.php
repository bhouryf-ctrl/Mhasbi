<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/** Remboursement d'un client à crédit (« il a payé ») : l'argent entre en caisse ou en banque ce jour-là. */
#[ORM\Entity]
#[ORM\Index(name: 'customer_payment_day', columns: ['cafe_id', 'paid_on'])]
class CustomerPayment
{
    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Cafe $cafe;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private CustomerAccount $customer;

    #[ORM\Column]
    private int $amount;

    /** cash, card ou d17 */
    #[ORM\Column(length: 6)]
    private string $method;

    #[ORM\Column(type: 'date_immutable')]
    private \DateTimeImmutable $paidOn;

    #[ORM\Column]
    private \DateTimeImmutable $createdAt;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?User $recordedBy;

    public function __construct(CustomerAccount $customer, int $amount, string $method, \DateTimeImmutable $paidOn, ?User $by)
    {
        $this->cafe = $customer->getCafe();
        $this->customer = $customer;
        $this->amount = $amount;
        $this->method = $method;
        $this->paidOn = $paidOn;
        $this->recordedBy = $by;
        $this->createdAt = new \DateTimeImmutable();
    }

    public function getId(): ?int
    {
        return $this->id;
    }

    public function getCustomer(): CustomerAccount
    {
        return $this->customer;
    }

    public function getAmount(): int
    {
        return $this->amount;
    }

    public function getMethod(): string
    {
        return $this->method;
    }

    public function getPaidOn(): \DateTimeImmutable
    {
        return $this->paidOn;
    }

    public function getCreatedAt(): \DateTimeImmutable
    {
        return $this->createdAt;
    }

    public function getRecordedBy(): ?User
    {
        return $this->recordedBy;
    }
}
