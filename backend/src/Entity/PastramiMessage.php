<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/**
 * Un message de la conversation avec Pastrami, le guide de l'application.
 * L'historique est propre à chaque compte (bouton « Effacer la conversation »).
 * Les messages de l'utilisateur servent aussi au quota quotidien de l'établissement.
 */
#[ORM\Entity]
#[ORM\Index(columns: ['user_id', 'created_at'])]
#[ORM\Index(columns: ['cafe_id', 'created_at'])]
class PastramiMessage
{
    public const USER = 'user';
    public const ASSISTANT = 'assistant';

    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\Column(type: 'datetime_immutable')]
    private \DateTimeImmutable $createdAt;

    /**
     * @param list<array<string, mixed>> $actions boutons proposés avec la réponse (écran, élément, visite, réponses rapides)
     */
    public function __construct(
        #[ORM\ManyToOne]
        #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
        private Cafe $cafe,
        #[ORM\ManyToOne]
        #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
        private User $user,
        #[ORM\Column(length: 10)]
        private string $role,
        #[ORM\Column(type: 'text')]
        private string $content,
        #[ORM\Column(type: 'json')]
        private array $actions = [],
        /** Réponse tirée de la carte de l'application, sans appel au modèle (non comptée dans le quota). */
        #[ORM\Column(options: ['default' => false])]
        private bool $local = false,
    ) {
        $this->createdAt = new \DateTimeImmutable();
    }

    public function getId(): ?int { return $this->id; }
    public function getCafe(): Cafe { return $this->cafe; }
    public function getUser(): User { return $this->user; }
    public function getRole(): string { return $this->role; }
    public function getContent(): string { return $this->content; }
    /** @return list<array<string, mixed>> */
    public function getActions(): array { return $this->actions; }
    public function isLocal(): bool { return $this->local; }
    /** Briefing du matin : une réponse sans question, gardée dans l'historique. */
    public function isBriefing(): bool { return [] !== array_filter($this->actions, static fn ($a) => 'briefing' === ($a['type'] ?? null)); }
    public function getCreatedAt(): \DateTimeImmutable { return $this->createdAt; }
}
