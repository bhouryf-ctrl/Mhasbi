<?php

namespace App\Entity;

use App\Repository\DiningTableRepository;
use Doctrine\ORM\Mapping as ORM;

/**
 * Table de la salle : son QR code (jeton propre à la table) et sa place sur le plan de salle.
 */
#[ORM\Entity(repositoryClass: DiningTableRepository::class)]
#[ORM\UniqueConstraint(name: 'dining_table_number', columns: ['cafe_id', 'number'])]
class DiningTable
{
    /** Taille maximale du plan de salle, en cases (une table se pose aussi entre deux cases) */
    public const PLAN_SIZE = 40;

    /** Le plan de départ, celui des tables d'avant les plans multiples */
    public const FIRST_PLAN = 1;

    public const ROUND = 'round';
    public const SQUARE = 'square';
    public const LONG = 'long';
    public const SHAPES = [self::ROUND, self::SQUARE, self::LONG];

    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Cafe $cafe;

    #[ORM\Column]
    private int $number;

    /** Nom libre (« Terrasse 3 ») ; sans nom, « Table N » */
    #[ORM\Column(length: 40, nullable: true)]
    private ?string $label = null;

    /** Jeton du QR code : non devinable, régénéré si le QR est perdu ou copié */
    #[ORM\Column(length: 32, unique: true)]
    private string $token;

    /** Place sur le plan de salle (colonne, ligne), null tant que le gérant ne l'a pas placée */
    #[ORM\Column(nullable: true)]
    private ?float $planX = null;

    #[ORM\Column(nullable: true)]
    private ?float $planY = null;

    /** Plan où elle est posée (intérieur, extérieur…), voir Cafe::getFloorPlans */
    #[ORM\Column(type: 'smallint', options: ['default' => self::FIRST_PLAN])]
    private int $plan = self::FIRST_PLAN;

    /** Forme dessinée ; null : d'après le nombre de places */
    #[ORM\Column(length: 6, nullable: true)]
    private ?string $shape = null;

    /** Tournée d'un quart de tour sur le plan */
    #[ORM\Column(options: ['default' => false])]
    private bool $rotated = false;

    /** Le client peut la choisir en ligne ; sinon elle ne se réserve que par l'équipe */
    #[ORM\Column(options: ['default' => true])]
    private bool $online = true;

    /** Bloquée par l'équipe (cassée, gardée…) : aucune nouvelle réservation, ni en ligne ni par l'équipe */
    #[ORM\Column(options: ['default' => false])]
    private bool $blocked = false;

    /** Serveur qui s'occupe de la table : les ventes validées sur cette table lui sont comptées */
    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?Employee $server = null;

    /** Nombre de places (null : non renseigné, pas de contrôle à la réservation) */
    #[ORM\Column(type: 'smallint', nullable: true)]
    private ?int $seats = null;

    /** Table retirée (nombre de tables réduit) : son QR code ne prend plus de commande */
    #[ORM\Column(options: ['default' => true])]
    private bool $active = true;

    public function __construct(Cafe $cafe, int $number)
    {
        $this->cafe = $cafe;
        $this->number = $number;
        $this->token = bin2hex(random_bytes(16));
    }

    public function getId(): ?int
    {
        return $this->id;
    }

    public function getCafe(): Cafe
    {
        return $this->cafe;
    }

    public function getNumber(): int
    {
        return $this->number;
    }

    /** Le QR code ne change pas : il est lié à la table, pas à son numéro. */
    public function setNumber(int $number): static
    {
        $this->number = $number;

        return $this;
    }

    public function getLabel(): ?string
    {
        return $this->label;
    }

    public function setLabel(?string $label): static
    {
        $label = null === $label ? null : trim($label);
        $this->label = '' === $label ? null : $label;

        return $this;
    }

    /** Nom affiché au client, sur le ticket et sur le plan */
    public function getDisplayName(): string
    {
        return $this->label ?? sprintf('Table %d', $this->number);
    }

    public function getToken(): string
    {
        return $this->token;
    }

    public function regenerateToken(): static
    {
        $this->token = bin2hex(random_bytes(16));

        return $this;
    }

    public function getPlanX(): ?float
    {
        return $this->planX;
    }

    public function getPlanY(): ?float
    {
        return $this->planY;
    }

    public function placeAt(?float $x, ?float $y): static
    {
        $this->planX = null === $x || null === $y ? null : $x;
        $this->planY = null === $x || null === $y ? null : $y;

        return $this;
    }

    public function getPlan(): int
    {
        return $this->plan;
    }

    public function setPlan(int $plan): static
    {
        $this->plan = $plan;

        return $this;
    }

    public function getSeats(): ?int
    {
        return $this->seats;
    }

    public function setSeats(?int $seats): static
    {
        $this->seats = null === $seats || $seats < 1 ? null : min($seats, 99);

        return $this;
    }

    public function getShape(): string
    {
        return $this->shape ?? ($this->seats > 4 ? self::LONG : self::SQUARE);
    }

    public function draw(?string $shape, bool $rotated): static
    {
        $this->shape = \in_array($shape, self::SHAPES, true) ? $shape : null;
        $this->rotated = $rotated;

        return $this;
    }

    public function isRotated(): bool
    {
        return $this->rotated;
    }

    public function isOnline(): bool
    {
        return $this->online;
    }

    public function setOnline(bool $online): static
    {
        $this->online = $online;

        return $this;
    }

    public function isBlocked(): bool
    {
        return $this->blocked;
    }

    public function setBlocked(bool $blocked): static
    {
        $this->blocked = $blocked;

        return $this;
    }

    /** Parti de l'équipe : la table n'a plus de serveur. */
    public function getServer(): ?Employee
    {
        return $this->server?->isActive() ? $this->server : null;
    }

    public function setServer(?Employee $server): static
    {
        $this->server = $server;

        return $this;
    }

    public function isActive(): bool
    {
        return $this->active;
    }

    public function setActive(bool $active): static
    {
        $this->active = $active;

        return $this;
    }
}
