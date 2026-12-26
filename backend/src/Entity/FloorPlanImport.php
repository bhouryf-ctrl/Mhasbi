<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/**
 * Photo ou PDF du plan de salle, envoyé pour être lu. Le résultat est une proposition : le plan de
 * l'établissement ne change que lorsque le gérant enregistre lui-même le plan vérifié.
 */
#[ORM\Entity]
#[ORM\Index(name: 'IDX_FLOOR_PLAN_IMPORT_CAFE', columns: ['cafe_id'])]
class FloorPlanImport
{
    public const READING = 'reading';
    public const READY = 'ready';
    public const FAILED = 'failed';
    /** Plan enregistré ou abandonné : l'image est effacée, la ligne reste pour compter les lectures du mois */
    public const CLOSED = 'closed';

    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Cafe $cafe;

    #[ORM\Column(length: 120, nullable: true)]
    private ?string $file;

    #[ORM\Column(length: 8)]
    private string $status = self::READING;

    /** file, limit, service ou unreadable */
    #[ORM\Column(length: 10, nullable: true)]
    private ?string $error = null;

    /** @var array<string, mixed>|null */
    #[ORM\Column(type: 'json', nullable: true)]
    private ?array $result = null;

    #[ORM\Column]
    private \DateTimeImmutable $createdAt;

    public function __construct(Cafe $cafe, string $file)
    {
        $this->cafe = $cafe;
        $this->file = $file;
        $this->createdAt = new \DateTimeImmutable();
    }

    public function getId(): ?int { return $this->id; }
    public function getCafe(): Cafe { return $this->cafe; }
    public function getFile(): ?string { return $this->file; }
    public function getStatus(): string { return $this->status; }
    public function getError(): ?string { return $this->error; }
    /** @return array<string, mixed>|null */
    public function getResult(): ?array { return $this->result; }
    public function getCreatedAt(): \DateTimeImmutable { return $this->createdAt; }

    /** @param array<string, mixed> $result */
    public function finish(array $result): void
    {
        $this->status = self::READY;
        $this->result = $result;
    }

    public function fail(string $error): void
    {
        $this->status = self::FAILED;
        $this->error = $error;
    }

    public function close(): void
    {
        $this->status = self::CLOSED;
        $this->file = null;
        $this->result = null;
    }
}
