<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/** Client qui a une carte de fidélité : reconnu à son numéro de téléphone. Ce qu'il a cumulé = la somme de ses LoyaltyMove. */
#[ORM\Entity]
#[ORM\UniqueConstraint(name: 'loyalty_member_phone', columns: ['cafe_id', 'phone'])]
class LoyaltyMember
{
    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\Column(length: 80, nullable: true)]
    private ?string $name = null;

    #[ORM\Column]
    private \DateTimeImmutable $createdAt;

    public function __construct(
        #[ORM\ManyToOne]
        #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
        private Cafe $cafe,
        /** Chiffres seulement, sans l'indicatif de la Tunisie (Loyalty::phone) */
        #[ORM\Column(length: 20)]
        private string $phone,
    ) {
        $this->createdAt = new \DateTimeImmutable();
    }

    public function getId(): ?int { return $this->id; }
    public function getCafe(): Cafe { return $this->cafe; }
    public function getPhone(): string { return $this->phone; }
    public function getName(): ?string { return $this->name; }
    public function getCreatedAt(): \DateTimeImmutable { return $this->createdAt; }

    public function setName(?string $name): void
    {
        $this->name = null === $name || '' === trim($name) ? null : mb_substr(trim($name), 0, 80);
    }
}
