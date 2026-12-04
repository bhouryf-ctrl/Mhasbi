<?php

namespace App\Entity;

use App\Repository\ApiTokenRepository;
use Doctrine\ORM\Mapping as ORM;

/**
 * Jeton d'accès de l'application mobile. Seule l'empreinte SHA-256 est stockée.
 */
#[ORM\Entity(repositoryClass: ApiTokenRepository::class)]
class ApiToken
{
    public const LIFETIME = '+30 days';

    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\Column(length: 64, unique: true)]
    private string $tokenHash;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private User $user;

    #[ORM\Column]
    private \DateTimeImmutable $expiresAt;

    /**
     * @return array{0: self, 1: string} le jeton et sa valeur en clair, à remettre une seule fois au client
     */
    public static function issue(User $user): array
    {
        $plain = bin2hex(random_bytes(32));
        $token = new self();
        $token->tokenHash = hash('sha256', $plain);
        $token->user = $user;
        $token->expiresAt = new \DateTimeImmutable(self::LIFETIME);

        return [$token, $plain];
    }

    public function getUser(): User
    {
        return $this->user;
    }

    public function isValid(): bool
    {
        return $this->expiresAt > new \DateTimeImmutable();
    }

    public function getExpiresAt(): \DateTimeImmutable
    {
        return $this->expiresAt;
    }
}
