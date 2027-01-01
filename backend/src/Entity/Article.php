<?php

namespace App\Entity;

use App\Repository\ArticleRepository;
use Doctrine\Common\Collections\ArrayCollection;
use Doctrine\Common\Collections\Collection;
use Doctrine\ORM\Mapping as ORM;

/**
 * Article vendu en caisse et affiché sur le menu QR, avec sa fiche recette.
 */
#[ORM\Entity(repositoryClass: ArticleRepository::class)]
#[ORM\UniqueConstraint(columns: ['cafe_id', 'name'])]
class Article
{
    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Cafe $cafe;

    #[ORM\Column(length: 120)]
    private string $name;

    /** Nom court sur les touches de la caisse et des commandes ; tickets et carte des clients gardent le nom complet */
    #[ORM\Column(length: 24, nullable: true)]
    private ?string $shortName = null;

    #[ORM\Column(length: 255, nullable: true)]
    private ?string $description = null;

    #[ORM\Column(length: 60, nullable: true)]
    private ?string $category = null;

    /** Prix de vente TTC en millimes. */
    #[ORM\Column]
    private int $salePrice = 0;

    /** Taux de TVA en pour cent, pour calculer la TVA collectée. */
    #[ORM\Column]
    private int $vatRate = 0;

    #[ORM\Column]
    private bool $visibleOnMenu = true;

    #[ORM\Column]
    private int $position = 0;

    /** Photo de l'article (clé de stockage), affichée dans « Ma journée ». */
    #[ORM\Column(length: 255, nullable: true)]
    private ?string $photo = null;

    /** @var Collection<int, RecipeLine> */
    #[ORM\OneToMany(targetEntity: RecipeLine::class, mappedBy: 'article', cascade: ['persist', 'remove'], orphanRemoval: true)]
    private Collection $recipe;

    /** Vendu au poids : le prix de vente est au kilo, la quantité vendue se compte en grammes */
    #[ORM\Column(options: ['default' => false])]
    private bool $soldByWeight = false;

    public function isSoldByWeight(): bool
    {
        return $this->soldByWeight;
    }

    public function setSoldByWeight(bool $byWeight): static
    {
        $this->soldByWeight = $byWeight;

        return $this;
    }

    /** Options proposées à la commande (voir ArticleOptions)
     * @var list<array{name: string, multiple: bool, required: bool, choices: list<array{name: string, price: int}>}> */
    #[ORM\Column(type: 'json', options: ['default' => '[]'])]
    private array $options = [];

    /** Poste qui prépare : kitchen, bar ou none ; vide : d'après la catégorie */
    #[ORM\Column(length: 8, nullable: true)]
    private ?string $station = null;

    /** Indisponible, choisi à la main : grisé sur la carte. Avec soldOutOn, pour cette journée seulement ; sans, jusqu'à nouvel ordre */
    #[ORM\Column(options: ['default' => false])]
    private bool $soldOut = false;

    #[ORM\Column(type: 'date_immutable', nullable: true)]
    private ?\DateTimeImmutable $soldOutOn = null;

    /** Remis en vente alors que le stock disait non : dernier mouvement de stock à ce moment-là (voir Availability) */
    #[ORM\Column(nullable: true)]
    private ?int $stockIgnoredAfter = null;

    public function isSoldOut(\DateTimeImmutable $businessDay): bool
    {
        return $this->soldOut && (null === $this->soldOutOn || $this->soldOutOn->format('Y-m-d') === $businessDay->format('Y-m-d'));
    }

    public function getSoldOutOn(): ?\DateTimeImmutable { return $this->soldOutOn; }
    public function getStockIgnoredAfter(): ?int { return $this->stockIgnoredAfter; }

    /** Indisponible pour la journée donnée, ou jusqu'à nouvel ordre (null) */
    public function markSoldOut(?\DateTimeImmutable $only): void
    {
        $this->soldOut = true;
        $this->soldOutOn = $only;
        $this->stockIgnoredAfter = null;
    }

    /** De nouveau en vente ; $stockIgnoredAfter : malgré un stock vide, tant qu'aucun achat ni comptage ne suit ce mouvement */
    public function markAvailable(?int $stockIgnoredAfter): void
    {
        $this->soldOut = false;
        $this->soldOutOn = null;
        $this->stockIgnoredAfter = $stockIgnoredAfter;
    }

    public function getOptions(): array { return $this->options; }
    public function setOptions(array $options): static { $this->options = $options; return $this; }
    public function getShortName(): ?string { return $this->shortName; }
    public function setShortName(?string $name): static { $this->shortName = '' === trim((string) $name) ? null : trim((string) $name); return $this; }
    public function getStation(): ?string { return $this->station; }
    public function setStation(?string $station): static { $this->station = $station; return $this; }

    public function __construct(Cafe $cafe, string $name, int $salePrice = 0)
    {
        $this->cafe = $cafe;
        $this->name = $name;
        $this->salePrice = $salePrice;
        // Taux de TVA de l'établissement : un article neuf ne part plus à 0 % sans qu'on l'ait choisi
        $this->vatRate = $cafe->getSalesVatRate() ?? 0;
        $this->recipe = new ArrayCollection();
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

    public function setName(string $name): static
    {
        $this->name = $name;

        return $this;
    }

    public function getDescription(): ?string
    {
        return $this->description;
    }

    public function setDescription(?string $description): static
    {
        $this->description = $description;

        return $this;
    }

    public function getCategory(): ?string
    {
        return $this->category;
    }

    public function setCategory(?string $category): static
    {
        $this->category = $category;

        return $this;
    }

    public function getSalePrice(): int
    {
        return $this->salePrice;
    }

    public function setSalePrice(int $salePrice): static
    {
        $this->salePrice = max(0, $salePrice);

        return $this;
    }

    public function getVatRate(): int
    {
        return $this->vatRate;
    }

    public function setVatRate(int $vatRate): static
    {
        $this->vatRate = $vatRate;

        return $this;
    }

    public function isVisibleOnMenu(): bool
    {
        return $this->visibleOnMenu;
    }

    public function setVisibleOnMenu(bool $visibleOnMenu): static
    {
        $this->visibleOnMenu = $visibleOnMenu;

        return $this;
    }

    public function getPhoto(): ?string
    {
        return $this->photo;
    }

    public function setPhoto(?string $photo): static
    {
        $this->photo = $photo;

        return $this;
    }

    public function getPosition(): int
    {
        return $this->position;
    }

    public function setPosition(int $position): static
    {
        $this->position = $position;

        return $this;
    }

    /** @return Collection<int, RecipeLine> */
    public function getRecipe(): Collection
    {
        return $this->recipe;
    }

    public function hasRecipe(): bool
    {
        return !$this->recipe->isEmpty();
    }

    /** Ajoute ou remplace la quantité d'un ingrédient dans la recette. */
    public function setIngredient(Product $product, int $quantity): static
    {
        foreach ($this->recipe as $line) {
            if ($line->getProduct() === $product) {
                if ($quantity <= 0) {
                    $this->recipe->removeElement($line);
                } else {
                    $line->setQuantity($quantity);
                }

                return $this;
            }
        }
        if ($quantity > 0) {
            $this->recipe->add(new RecipeLine($this, $product, $quantity));
        }

        return $this;
    }

    public function clearRecipe(): void
    {
        $this->recipe->clear();
    }
}
