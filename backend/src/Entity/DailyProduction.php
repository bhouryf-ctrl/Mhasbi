<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/**
 * Production du jour d'un article (pâtisserie, viennoiserie) et ce qui reste invendu le soir.
 * Sert à conseiller la quantité à préparer le lendemain ; ne touche pas au stock.
 */
#[ORM\Entity]
#[ORM\UniqueConstraint(name: 'daily_production_one', columns: ['cafe_id', 'made_on', 'article_id'])]
class DailyProduction
{
    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Cafe $cafe;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Article $article;

    #[ORM\Column(type: 'date_immutable')]
    private \DateTimeImmutable $madeOn;

    /** Pièces préparées */
    #[ORM\Column]
    private int $made = 0;

    /** Pièces restées invendues le soir ; null tant qu'elles ne sont pas comptées */
    #[ORM\Column(nullable: true)]
    private ?int $unsold = null;

    public function __construct(Cafe $cafe, Article $article, \DateTimeImmutable $madeOn)
    {
        $this->cafe = $cafe;
        $this->article = $article;
        $this->madeOn = $madeOn;
    }

    public function getId(): ?int
    {
        return $this->id;
    }

    public function getCafe(): Cafe
    {
        return $this->cafe;
    }

    public function getArticle(): Article
    {
        return $this->article;
    }

    public function getMadeOn(): \DateTimeImmutable
    {
        return $this->madeOn;
    }

    public function getMade(): int
    {
        return $this->made;
    }

    public function setMade(int $made): void
    {
        $this->made = max(0, $made);
    }

    public function getUnsold(): ?int
    {
        return $this->unsold;
    }

    public function setUnsold(?int $unsold): void
    {
        $this->unsold = null === $unsold ? null : max(0, min($unsold, $this->made));
    }

    /** Pièces vendues (préparées moins invendues), connues une fois les invendus comptés */
    public function getSold(): ?int
    {
        return null === $this->unsold ? null : $this->made - $this->unsold;
    }
}
