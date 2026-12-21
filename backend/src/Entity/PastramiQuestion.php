<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/**
 * Question à laquelle Pastrami n'a pas su répondre, reformulée sans données personnelles.
 * Le propriétaire les consulte (Réglages) : elles servent à compléter la carte de l'application.
 */
#[ORM\Entity]
#[ORM\Index(columns: ['cafe_id', 'created_at'])]
class PastramiQuestion
{
    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\Column(type: 'datetime_immutable')]
    private \DateTimeImmutable $createdAt;

    public function __construct(
        #[ORM\ManyToOne]
        #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
        private Cafe $cafe,
        #[ORM\Column(length: 300)]
        private string $question,
        #[ORM\Column(length: 40, nullable: true)]
        private ?string $screen = null,
    ) {
        $this->question = mb_substr(trim($question), 0, 300);
        $this->createdAt = new \DateTimeImmutable();
    }

    public function getId(): ?int { return $this->id; }
    public function getQuestion(): string { return $this->question; }
    public function getScreen(): ?string { return $this->screen; }
    public function getCreatedAt(): \DateTimeImmutable { return $this->createdAt; }
}
