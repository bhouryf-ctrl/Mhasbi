<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/**
 * Réponse du gérant à une décision proposée (« Que faire cette semaine », décisions à confirmer) :
 * confirmée (« je le fais ») ou écartée. Une décision répondue n'est plus proposée la même semaine.
 */
#[ORM\Entity]
#[ORM\UniqueConstraint(name: 'decision_choice_one', columns: ['cafe_id', 'decision_key'])]
class DecisionChoice
{
    public const STATUSES = ['confirmed', 'dismissed'];

    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Cafe $cafe;

    /** Ex. « price:12:2027-W02 » : genre, sujet, semaine */
    #[ORM\Column(length: 120)]
    private string $decisionKey;

    #[ORM\Column(length: 10)]
    private string $status;

    #[ORM\Column(length: 200)]
    private string $title;

    #[ORM\Column(length: 120)]
    private string $decidedBy;

    #[ORM\Column(type: 'datetime_immutable')]
    private \DateTimeImmutable $decidedAt;

    public function __construct(Cafe $cafe, string $key, string $status, string $title, string $by)
    {
        $this->cafe = $cafe;
        $this->decisionKey = $key;
        $this->status = $status;
        $this->title = mb_substr($title, 0, 200);
        $this->decidedBy = mb_substr($by, 0, 120);
        $this->decidedAt = new \DateTimeImmutable();
    }

    public function getId(): ?int { return $this->id; }
    public function getCafe(): Cafe { return $this->cafe; }
    public function getDecisionKey(): string { return $this->decisionKey; }
    public function getStatus(): string { return $this->status; }
    public function getTitle(): string { return $this->title; }
    public function getDecidedBy(): string { return $this->decidedBy; }
    public function getDecidedAt(): \DateTimeImmutable { return $this->decidedAt; }
}
