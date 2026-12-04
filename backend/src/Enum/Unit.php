<?php

namespace App\Enum;

/**
 * Unité de base dans laquelle un produit est stocké.
 * Toutes les quantités de stock sont des entiers dans cette unité.
 */
enum Unit: string
{
    case Gram = 'g';
    case Milliliter = 'ml';
    case Piece = 'u';

    public function label(): string
    {
        return match ($this) {
            self::Gram => 'g',
            self::Milliliter => 'ml',
            self::Piece => 'unité',
        };
    }
}
