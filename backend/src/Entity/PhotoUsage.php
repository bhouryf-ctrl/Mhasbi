<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/** Photos (et tickets de caisse comptés à part) lus automatiquement par un établissement dans un mois (AAAA-MM). Écrit par PhotoAllowance. */
#[ORM\Entity]
class PhotoUsage
{
    #[ORM\Id]
    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Cafe $cafe;

    #[ORM\Id]
    #[ORM\Column(length: 7)]
    private string $month;

    #[ORM\Column]
    private int $photos;

    /** Tickets lus par une formule qui ne lit que les tickets */
    #[ORM\Column(options: ['default' => 0])]
    private int $tickets = 0;

    public function __construct(Cafe $cafe, string $month, int $photos)
    {
        $this->cafe = $cafe;
        $this->month = $month;
        $this->photos = $photos;
    }

    public function getCafe(): Cafe { return $this->cafe; }
    public function getMonth(): string { return $this->month; }
    public function getPhotos(): int { return $this->photos; }
    public function getTickets(): int { return $this->tickets; }
}
