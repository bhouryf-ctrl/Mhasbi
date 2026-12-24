<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/**
 * Client à crédit (« kredi ») : il prend maintenant et paie plus tard. Ce qu'il doit = ses tickets à crédit
 * moins ce qu'il a remboursé.
 */
#[ORM\Entity]
#[ORM\UniqueConstraint(name: 'customer_account_name', columns: ['cafe_id', 'name_key'])]
class CustomerAccount
{
    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Cafe $cafe;

    #[ORM\Column(length: 80)]
    private string $name;

    /** Nom sans accents ni majuscules : « Sami » et « sami » sont le même client */
    #[ORM\Column(length: 80)]
    private string $nameKey;

    #[ORM\Column(length: 30, nullable: true)]
    private ?string $phone = null;

    /** Plafond de crédit en millimes ; null : pas de plafond */
    #[ORM\Column(nullable: true)]
    private ?int $creditLimit = null;

    #[ORM\Column]
    private \DateTimeImmutable $createdAt;

    public function __construct(Cafe $cafe, string $name)
    {
        $this->cafe = $cafe;
        $this->rename($name);
        $this->createdAt = new \DateTimeImmutable();
    }

    public static function key(string $name): string
    {
        return mb_substr(\App\Service\Text::key($name), 0, 80);
    }

    public function getId(): ?int
    {
        return $this->id;
    }

    public function getCafe(): Cafe
    {
        return $this->cafe;
    }

    public function getName(): string
    {
        return $this->name;
    }

    public function rename(string $name): void
    {
        $this->name = mb_substr(trim($name), 0, 80);
        $this->nameKey = self::key($name);
    }

    public function getPhone(): ?string
    {
        return $this->phone;
    }

    public function setPhone(?string $phone): void
    {
        $this->phone = null === $phone || '' === trim($phone) ? null : mb_substr(trim($phone), 0, 30);
    }

    public function getCreditLimit(): ?int
    {
        return $this->creditLimit;
    }

    public function setCreditLimit(?int $limit): void
    {
        $this->creditLimit = null !== $limit && $limit > 0 ? $limit : null;
    }

    public function getCreatedAt(): \DateTimeImmutable
    {
        return $this->createdAt;
    }
}
