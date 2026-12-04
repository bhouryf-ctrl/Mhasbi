<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/**
 * Un ingrédient de la fiche recette : quantité retirée du stock pour une vente.
 */
#[ORM\Entity]
#[ORM\UniqueConstraint(columns: ['article_id', 'product_id'])]
class RecipeLine
{
    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\ManyToOne(inversedBy: 'recipe')]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Article $article;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Product $product;

    /** Quantité par vente, en unité de base du produit. */
    #[ORM\Column]
    private int $quantity;

    public function __construct(Article $article, Product $product, int $quantity)
    {
        $this->article = $article;
        $this->product = $product;
        $this->quantity = $quantity;
    }

    public function getArticle(): Article
    {
        return $this->article;
    }

    public function getProduct(): Product
    {
        return $this->product;
    }

    public function getQuantity(): int
    {
        return $this->quantity;
    }

    public function setQuantity(int $quantity): void
    {
        $this->quantity = $quantity;
    }
}
