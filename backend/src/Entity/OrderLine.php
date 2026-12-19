<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/**
 * Ligne d'une commande express : article, prix de la carte au moment de la commande, quantité.
 */
#[ORM\Entity]
class OrderLine
{
    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\ManyToOne(inversedBy: 'lines')]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private TableOrder $order;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?Article $article;

    /** Nom de l'article au moment de la commande : le ticket reste lisible si l'article change */
    #[ORM\Column(length: 120)]
    private string $label;

    /** Prix unitaire TTC en millimes */
    #[ORM\Column]
    private int $unitPrice;

    /** Taux de TVA en pour cent */
    #[ORM\Column(options: ['default' => 0])]
    private int $vatRate;

    #[ORM\Column]
    private int $quantity;

    public function __construct(Article $article, int $quantity)
    {
        $this->article = $article;
        $this->label = $article->getName();
        $this->unitPrice = $article->getSalePrice();
        $this->vatRate = $article->getVatRate();
        $this->quantity = $quantity;
    }

    /** @internal appelé par TableOrder::addLine() */
    public function attachTo(TableOrder $order): void
    {
        $this->order = $order;
    }

    public function getId(): ?int
    {
        return $this->id;
    }

    public function getArticle(): ?Article
    {
        return $this->article;
    }

    public function getLabel(): string
    {
        return $this->label;
    }

    public function getUnitPrice(): int
    {
        return $this->unitPrice;
    }

    public function getVatRate(): int
    {
        return $this->vatRate;
    }

    public function getQuantity(): int
    {
        return $this->quantity;
    }

    public function setQuantity(int $quantity): static
    {
        $this->quantity = $quantity;

        return $this;
    }

    public function getAmount(): int
    {
        return $this->unitPrice * $this->quantity;
    }
}
