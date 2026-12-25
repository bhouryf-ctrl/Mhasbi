<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/**
 * Commande de gâteau d'un client : description, date et heure de retrait, prix, acompte versé.
 * Rappelée la veille et le jour du retrait. Avec la caisse ouverte, l'acompte et le solde font chacun
 * un ticket de caisse ; sans caisse, la vente s'enregistre au retrait, comme d'habitude.
 */
#[ORM\Entity]
#[ORM\Index(name: 'cake_order_pickup', columns: ['cafe_id', 'pickup_at'])]
class CakeOrder
{
    public const STATUSES = ['pending' => 'À préparer', 'ready' => 'Prête', 'collected' => 'Retirée', 'cancelled' => 'Annulée'];

    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Cafe $cafe;

    #[ORM\Column(length: 80)]
    private string $customerName;

    #[ORM\Column(length: 30, nullable: true)]
    private ?string $phone = null;

    /** Ce que le client veut : gâteau, taille, parfum, inscription… */
    #[ORM\Column(length: 500)]
    private string $description;

    #[ORM\Column]
    private \DateTimeImmutable $pickupAt;

    /** Prix convenu, en millimes */
    #[ORM\Column]
    private int $price = 0;

    /** Acompte versé, en millimes */
    #[ORM\Column]
    private int $deposit = 0;

    /** Taux de TVA du gâteau, en pour cent */
    #[ORM\Column(options: ['default' => 0])]
    private int $vatRate = 0;

    #[ORM\Column(length: 10)]
    private string $status = 'pending';

    #[ORM\Column]
    private \DateTimeImmutable $createdAt;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(onDelete: 'SET NULL')]
    private ?User $createdBy = null;

    public function __construct(Cafe $cafe, string $customerName, string $description, \DateTimeImmutable $pickupAt, ?User $by)
    {
        $this->cafe = $cafe;
        $this->customerName = $customerName;
        $this->description = $description;
        $this->pickupAt = $pickupAt;
        $this->createdBy = $by;
        $this->createdAt = new \DateTimeImmutable();
    }

    public function getId(): ?int { return $this->id; }
    public function getCafe(): Cafe { return $this->cafe; }
    public function getCustomerName(): string { return $this->customerName; }
    public function setCustomerName(string $v): void { $this->customerName = $v; }
    public function getPhone(): ?string { return $this->phone; }
    public function setPhone(?string $v): void { $this->phone = null === $v || '' === trim($v) ? null : trim($v); }
    public function getDescription(): string { return $this->description; }
    public function setDescription(string $v): void { $this->description = $v; }
    public function getPickupAt(): \DateTimeImmutable { return $this->pickupAt; }
    public function setPickupAt(\DateTimeImmutable $v): void { $this->pickupAt = $v; }
    public function getPrice(): int { return $this->price; }
    public function setPrice(int $v): void { $this->price = max(0, $v); }
    public function getDeposit(): int { return $this->deposit; }
    public function setDeposit(int $v): void { $this->deposit = max(0, $v); }
    public function getVatRate(): int { return $this->vatRate; }
    public function setVatRate(int $v): void { $this->vatRate = $v; }
    public function getStatus(): string { return $this->status; }
    public function setStatus(string $v): void { $this->status = $v; }
    public function getCreatedAt(): \DateTimeImmutable { return $this->createdAt; }
    public function getCreatedBy(): ?User { return $this->createdBy; }

    /** Reste à payer au retrait */
    public function getBalance(): int
    {
        return max(0, $this->price - $this->deposit);
    }
}
