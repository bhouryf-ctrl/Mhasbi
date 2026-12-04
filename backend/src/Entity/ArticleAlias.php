<?php

namespace App\Entity;

use App\Repository\ArticleAliasRepository;
use App\Service\Text;
use Doctrine\ORM\Mapping as ORM;

/**
 * Correspondance apprise : libellé imprimé sur le bordereau de caisse → article.
 */
#[ORM\Entity(repositoryClass: ArticleAliasRepository::class)]
#[ORM\UniqueConstraint(columns: ['cafe_id', 'label_key'])]
class ArticleAlias
{
    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Cafe $cafe;

    #[ORM\Column(length: 255)]
    private string $labelKey;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Article $article;

    public function __construct(string $label, Article $article)
    {
        $this->cafe = $article->getCafe();
        $this->labelKey = Text::key($label);
        $this->article = $article;
    }

    public function getLabelKey(): string
    {
        return $this->labelKey;
    }

    public function getArticle(): Article
    {
        return $this->article;
    }

    public function setArticle(Article $article): void
    {
        $this->article = $article;
    }
}
