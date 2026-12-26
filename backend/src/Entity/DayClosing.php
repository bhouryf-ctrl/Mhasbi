<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/**
 * Journée clôturée par le gérant ou le propriétaire. La ligne disparaît quand la journée est rouverte.
 * Rien à voir avec la clôture Z de la caisse fiscale, qui ne se rouvre jamais.
 */
#[ORM\Entity]
#[ORM\UniqueConstraint(columns: ['cafe_id', 'day'])]
class DayClosing
{
    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\Column]
    private \DateTimeImmutable $closedAt;

    public function __construct(
        #[ORM\ManyToOne]
        #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
        private Cafe $cafe,
        #[ORM\Column(type: 'date_immutable')]
        private \DateTimeImmutable $day,
        #[ORM\ManyToOne]
        #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
        private ?User $closedBy,
        /** Argent retiré du tiroir en fermant (millimes) ; null : pas indiqué */
        #[ORM\Column(nullable: true)]
        private ?int $taken = null,
        /** Argent laissé dans le tiroir pour le lendemain (millimes) */
        #[ORM\Column(nullable: true)]
        private ?int $kept = null,
    ) {
        $this->closedAt = new \DateTimeImmutable();
    }

    public function getId(): ?int { return $this->id; }
    public function getCafe(): Cafe { return $this->cafe; }
    public function getDay(): \DateTimeImmutable { return $this->day; }
    public function getClosedAt(): \DateTimeImmutable { return $this->closedAt; }
    public function getClosedBy(): ?User { return $this->closedBy; }
    public function getTaken(): ?int { return $this->taken; }
    public function getKept(): ?int { return $this->kept; }
}
