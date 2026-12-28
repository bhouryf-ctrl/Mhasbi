<?php

namespace App\Entity;

use App\Service\Menu\ArticleOptions;
use App\Service\Menu\TimedPrices;
use App\Service\Menu\WeightPortions;
use App\Service\Register\RegisterSales;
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

    /** Vendu au poids : grammes d'une part ; le prix unitaire est celui de la part */
    #[ORM\Column(nullable: true)]
    private ?int $grams = null;

    /** Choix faits pour ce plat, avec leur prix au moment de la commande (compris dans le prix unitaire)
     * @var list<array{group: string, choice: string, price: int}> */
    #[ORM\Column(type: 'json', options: ['default' => '[]'])]
    private array $options = [];

    /** Remarque pour ce plat seulement (« sans oignon ») */
    #[ORM\Column(length: 120, nullable: true)]
    private ?string $note = null;

    /** Poste qui prépare : kitchen, bar ou none */
    #[ORM\Column(length: 8, nullable: true)]
    private ?string $station = null;

    /** Prêt : la cuisine ou le bar l'a annoncé */
    #[ORM\Column(nullable: true)]
    private ?\DateTimeImmutable $readyAt = null;

    /** Part de la remise partenaire sur cette ligne, en millimes */
    #[ORM\Column(options: ['default' => 0])]
    private int $discount = 0;

    /**
     * @param list<array{group: string, choice: string, price: int}> $options choix déjà vérifiés (ArticleOptions::resolve)
     * @param \DateTimeImmutable|null                                 $at      heure du prix : maintenant, ou celle où le client a ouvert la carte
     */
    public function __construct(Article $article, int $quantity, array $options = [], ?string $note = null, ?int $grams = null, ?\DateTimeImmutable $at = null)
    {
        $this->grams = $grams;
        $this->options = $options;
        $this->note = null === $note || '' === trim($note) ? null : mb_substr(trim($note), 0, 120);
        $this->station = ArticleOptions::station($article);
        $this->article = $article;
        $weight = null === $grams ? '' : ' · '.RegisterSales::weight($grams);
        $this->label = mb_substr($article->getName(), 0, 120 - mb_strlen($weight)).$weight;
        $this->unitPrice = (null === $grams ? TimedPrices::price($article, $at) : WeightPortions::price($article, $grams, $at)) + array_sum(array_column($options, 'price'));
        $this->vatRate = $article->getVatRate();
        $this->quantity = $quantity;
    }

    /** Le même plat, au même prix, pour une autre commande */
    public function copy(int $quantity): self
    {
        $line = clone $this;
        $line->id = null;
        $line->quantity = $quantity;

        return $line;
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

    /** @return list<array{group: string, choice: string, price: int}> */
    public function getOptions(): array
    {
        return $this->options;
    }

    public function getNote(): ?string
    {
        return $this->note;
    }

    /** Choix et remarque sur une ligne : « Saignant, Frites · sans sel » ; vide sans option */
    public function getDetail(): string
    {
        return implode(' · ', array_filter([ArticleOptions::text($this->options), $this->note]));
    }

    public function getStation(): string
    {
        return $this->station ?? ArticleOptions::KITCHEN;
    }

    public function getReadyAt(): ?\DateTimeImmutable
    {
        return $this->readyAt;
    }

    public function setReady(bool $ready): void
    {
        $this->readyAt = $ready ? ($this->readyAt ?? new \DateTimeImmutable()) : null;
    }

    public function getUnitPrice(): int
    {
        return $this->unitPrice;
    }

    public function getDiscount(): int
    {
        return $this->discount;
    }

    public function setDiscount(int $discount): void
    {
        $this->discount = max(0, $discount);
    }

    public function getVatRate(): int
    {
        return $this->vatRate;
    }

    public function getQuantity(): int
    {
        return $this->quantity;
    }

    /** Quantité pour la vente du jour et le stock : en grammes au poids (la recette est pour 1 g), en pièces sinon */
    public function getSoldQuantity(): int
    {
        return $this->quantity * ($this->grams ?? 1);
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
