<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/**
 * Ligne de vente lue sur le bordereau : libellé, quantité, montant.
 */
#[ORM\Entity]
class SaleLine
{
    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\ManyToOne(inversedBy: 'lines')]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private CashClosure $closure;

    #[ORM\Column]
    private int $position = 0;

    #[ORM\Column(length: 255)]
    private string $label;

    #[ORM\Column]
    private int $quantity;

    /** Montant TTC de la ligne en millimes, si imprimé sur le bordereau. */
    #[ORM\Column(nullable: true)]
    private ?int $amount;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?Article $article = null;

    /** @var array<string, float> */
    #[ORM\Column(type: 'json')]
    private array $confidence = [];

    /** @param array<string, float> $confidence */
    public function __construct(string $label, int $quantity, ?int $amount = null, array $confidence = [])
    {
        $this->label = trim($label);
        $this->quantity = $quantity;
        $this->amount = $amount;
        $this->confidence = $confidence;
    }

    /** @internal appelé par CashClosure::addLine() */
    public function attachTo(CashClosure $closure, int $position): void
    {
        $this->closure = $closure;
        $this->position = $position;
    }

    public function getId(): ?int
    {
        return $this->id;
    }

    public function getClosure(): CashClosure
    {
        return $this->closure;
    }

    public function getLabel(): string
    {
        return $this->label;
    }

    public function getQuantity(): int
    {
        return $this->quantity;
    }

    public function getAmount(): ?int
    {
        return $this->amount;
    }

    public function getArticle(): ?Article
    {
        return $this->article;
    }

    public function setArticle(?Article $article): static
    {
        $this->article = $article;

        return $this;
    }

    /** @return array<string, float> */
    public function getConfidence(): array
    {
        return $this->confidence;
    }
}
