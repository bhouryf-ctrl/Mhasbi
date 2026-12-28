<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/**
 * Une ligne de la carte de fidélité : un passage payé (visites et montant en plus) ou un cadeau pris (en moins).
 * Rattachée à son ticket : annulé, il ne compte plus. Un ticket ne donne qu'un passage et qu'un cadeau.
 */
#[ORM\Entity]
#[ORM\UniqueConstraint(name: 'loyalty_move_order', columns: ['order_id', 'kind'])]
#[ORM\UniqueConstraint(name: 'loyalty_move_ticket', columns: ['ticket_id', 'kind'])]
class LoyaltyMove
{
    public const EARN = 'earn';
    public const GIFT = 'gift';

    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\Column]
    private \DateTimeImmutable $createdAt;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?TableOrder $order = null;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?RegisterTicket $ticket = null;

    public function __construct(
        #[ORM\ManyToOne]
        #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
        private LoyaltyMember $member,
        #[ORM\Column(length: 4)]
        private string $kind,
        TableOrder|RegisterTicket $sale,
        /** Visites ajoutées, ou retirées par un cadeau */
        #[ORM\Column]
        private int $visits,
        /** Millimes dépensés, ou retirés par un cadeau */
        #[ORM\Column]
        private int $amount,
        /** Cadeau : prix de l'article offert, en millimes */
        #[ORM\Column(options: ['default' => 0])]
        private int $giftValue = 0,
        #[ORM\Column(length: 120, nullable: true)]
        private ?string $giftLabel = null,
        #[ORM\ManyToOne]
        #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
        private ?User $createdBy = null,
    ) {
        $sale instanceof TableOrder ? $this->order = $sale : $this->ticket = $sale;
        $this->createdAt = new \DateTimeImmutable();
    }

    public function getId(): ?int { return $this->id; }
    public function getMember(): LoyaltyMember { return $this->member; }
    public function getKind(): string { return $this->kind; }
    public function getVisits(): int { return $this->visits; }
    public function getAmount(): int { return $this->amount; }
    public function getGiftValue(): int { return $this->giftValue; }
    public function getGiftLabel(): ?string { return $this->giftLabel; }
    public function getCreatedBy(): ?User { return $this->createdBy; }
    public function getCreatedAt(): \DateTimeImmutable { return $this->createdAt; }
}
