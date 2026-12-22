<?php

namespace App\Entity;

use Doctrine\DBAL\Types\Types;
use Doctrine\ORM\Mapping as ORM;

/** Un navigateur (téléphone ou ordinateur) qui accepte les notifications d'un compte. */
#[ORM\Entity]
class PushSubscription
{
    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private User $user;

    /** Adresse du service de notification du navigateur (unique par navigateur). */
    #[ORM\Column(type: Types::TEXT, unique: true)]
    private string $endpoint;

    /** Clé publique du navigateur (base64url). */
    #[ORM\Column(length: 120)]
    private string $p256dh;

    /** Secret d'authentification du navigateur (base64url). */
    #[ORM\Column(length: 60)]
    private string $auth;

    #[ORM\Column]
    private \DateTimeImmutable $createdAt;

    public function __construct(User $user, string $endpoint, string $p256dh, string $auth)
    {
        $this->user = $user;
        $this->endpoint = $endpoint;
        $this->p256dh = $p256dh;
        $this->auth = $auth;
        $this->createdAt = new \DateTimeImmutable();
    }

    public function update(User $user, string $p256dh, string $auth): void
    {
        $this->user = $user;
        $this->p256dh = $p256dh;
        $this->auth = $auth;
    }

    public function getId(): ?int { return $this->id; }
    public function getUser(): User { return $this->user; }
    public function getEndpoint(): string { return $this->endpoint; }
    public function getP256dh(): string { return $this->p256dh; }
    public function getAuth(): string { return $this->auth; }
}
