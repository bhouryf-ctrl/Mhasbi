<?php

namespace App\Enum;

/**
 * Activité de l'établissement : détermine le catalogue proposé à l'inscription
 * et le vocabulaire de la page publique (carte ou catalogue).
 */
enum BusinessType: string
{
    case Cafe = 'cafe';
    case Restaurant = 'restaurant';
    case Bakery = 'bakery';
    case Grocery = 'grocery';
    case Shop = 'shop';
    case Other = 'other';

    public function label(): string
    {
        return match ($this) {
            self::Cafe => 'Café, salon de thé',
            self::Restaurant => 'Restaurant, fast-food',
            self::Bakery => 'Boulangerie, pâtisserie',
            self::Grocery => 'Épicerie, supérette',
            self::Shop => 'Boutique, commerce de détail',
            self::Other => 'Autre activité',
        };
    }

    /** Les recettes (fiches techniques) n'ont de sens que si l'on transforme des produits. */
    public function transformsProducts(): bool
    {
        return \in_array($this, [self::Cafe, self::Restaurant, self::Bakery], true);
    }

    /** Titre de la page publique ouverte par le QR code. */
    public function publicPageTitle(): string
    {
        return $this->transformsProducts() ? 'Carte' : 'Nos articles et nos prix';
    }
}
