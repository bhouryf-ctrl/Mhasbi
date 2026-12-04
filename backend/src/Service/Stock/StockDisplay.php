<?php

namespace App\Service\Stock;

use App\Entity\Product;

/**
 * Formulation lisible d'un stock : « 3 bouteilles pleines + 420 ml » pour les produits
 * à contenant (sirops), sinon la quantité dans l'unité la plus lisible.
 */
final class StockDisplay
{
    public function describe(Product $product): string
    {
        $quantity = $product->getQuantity();
        $size = $product->getContainerSize();
        $unit = $product->getUnit()->label();

        if (null !== $size && $quantity > 0) {
            $full = intdiv($quantity, $size);
            $rest = $quantity % $size;
            $parts = [];
            if ($full > 0) {
                $parts[] = $full.' plein'.($full > 1 ? 's' : '');
            }
            if ($rest > 0) {
                $parts[] = 'entamé : '.$rest.' '.$unit;
            }

            return implode(' + ', $parts);
        }

        return match ($unit) {
            'g' => abs($quantity) >= 1000 ? self::decimal($quantity / 1000).' kg' : $quantity.' g',
            'ml' => abs($quantity) >= 1000 ? self::decimal($quantity / 1000).' l' : $quantity.' ml',
            default => $quantity.' '.$unit.(abs($quantity) > 1 ? 's' : ''),
        };
    }

    private static function decimal(float $value): string
    {
        return rtrim(rtrim(number_format($value, 3, ',', ' '), '0'), ',');
    }
}
