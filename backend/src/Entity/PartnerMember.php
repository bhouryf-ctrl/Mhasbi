<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/** Membre d'un partenaire : nom, téléphone, et la carte membre (QR) qui porte son code. */
#[ORM\Entity]
#[ORM\Index(columns: ['partner_id'], name: 'IDX_PARTNER_MEMBER_PARTNER')]
#[ORM\UniqueConstraint(name: 'UNIQ_PARTNER_MEMBER_CODE', columns: ['card_code'])]
class PartnerMember
{
    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\Column(length: 16)]
    private string $cardCode;

    #[ORM\Column]
    private \DateTimeImmutable $createdAt;

    public function __construct(
        #[ORM\ManyToOne]
        #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
        private Partner $partner,
        #[ORM\Column(length: 80)]
        private string $name,
        /** Chiffres seulement (ex. 21698123456) */
        #[ORM\Column(length: 20, nullable: true)]
        private ?string $phone = null,
    ) {
        $this->cardCode = strtoupper(bin2hex(random_bytes(5)));
        $this->createdAt = new \DateTimeImmutable();
    }

    public function getId(): ?int { return $this->id; }
    public function getPartner(): Partner { return $this->partner; }
    public function getName(): string { return $this->name; }
    public function getPhone(): ?string { return $this->phone; }
    public function getCardCode(): string { return $this->cardCode; }
    public function getCreatedAt(): \DateTimeImmutable { return $this->createdAt; }
}
