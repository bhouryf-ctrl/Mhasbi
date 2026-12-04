<?php

namespace App\Service\Stock;

use App\Entity\Lot;
use App\Entity\Product;
use App\Enum\ValuationMethod;

/**
 * Calcule les entrées et sorties de stock et leur valeur selon PEPS, CMUP ou DEPS.
 *
 * Invariant : la somme des quantités restantes des lots = max(stock du produit, 0).
 * Les lots sont tenus quelle que soit la méthode, pour qu'un changement de méthode
 * reparte d'un état exact.
 *
 * Coûts unitaires en millimes par unité de base ; valeurs renvoyées en millimes entiers.
 */
final class StockValuator
{
    /**
     * Entrée en stock. Si le stock était négatif (ventes avant l'arrivée d'une facture),
     * le nouveau lot comble d'abord ce manque.
     */
    public function receive(Product $product, int $quantity, float $unitCost, \DateTimeImmutable $date): ?Lot
    {
        if ($quantity <= 0) {
            throw new \InvalidArgumentException('La quantité reçue doit être positive.');
        }

        $current = $product->getQuantity();
        if ($current > 0 && $product->getAverageCost() > 0) {
            $average = ($current * $product->getAverageCost() + $quantity * $unitCost) / ($current + $quantity);
        } else {
            $average = $unitCost;
        }
        $product->setAverageCost($average);
        $product->setLastCost($unitCost);
        $product->setQuantity($current + $quantity);

        $lotQuantity = $current < 0 ? $quantity + $current : $quantity;
        if ($lotQuantity <= 0) {
            return null;
        }
        $lot = new Lot($product, $date, $lotQuantity, $unitCost);
        $product->addLot($lot);

        return $lot;
    }

    /**
     * Sortie de stock. Renvoie la valeur sortie en millimes (positive).
     * Une sortie supérieure au stock est acceptée : le stock devient négatif et
     * l'excédent est valorisé au dernier coût connu.
     */
    public function consume(Product $product, int $quantity, ValuationMethod $method): int
    {
        if ($quantity <= 0) {
            throw new \InvalidArgumentException('La quantité sortie doit être positive.');
        }

        $lots = array_values(array_filter(
            $product->getLots()->toArray(),
            static fn (Lot $lot) => $lot->getRemainingQuantity() > 0,
        ));
        usort($lots, static fn (Lot $a, Lot $b) => [$a->getReceivedAt(), $a->getId() ?? PHP_INT_MAX] <=> [$b->getReceivedAt(), $b->getId() ?? PHP_INT_MAX]);
        if (ValuationMethod::Lifo === $method) {
            $lots = array_reverse($lots);
        }

        $remaining = $quantity;
        $lotCost = 0.0;
        foreach ($lots as $lot) {
            if (0 === $remaining) {
                break;
            }
            $taken = $lot->take($remaining);
            $lotCost += $taken * $lot->getUnitCost();
            $remaining -= $taken;
        }
        $fallbackCost = $product->getAverageCost() > 0 ? $product->getAverageCost() : $product->getLastCost();
        $lotCost += $remaining * $fallbackCost;

        $cost = ValuationMethod::WeightedAverage === $method
            ? $quantity * $fallbackCost
            : $lotCost;

        $product->setQuantity($product->getQuantity() - $quantity);

        return (int) round($cost);
    }

    /** Valeur du stock en millimes selon la méthode. */
    public function stockValue(Product $product, ValuationMethod $method): int
    {
        if ($product->getQuantity() <= 0) {
            return 0;
        }
        if (ValuationMethod::WeightedAverage === $method) {
            return (int) round($product->getQuantity() * $product->getAverageCost());
        }

        $value = 0.0;
        foreach ($product->getLots() as $lot) {
            $value += $lot->getRemainingQuantity() * $lot->getUnitCost();
        }

        return (int) round($value);
    }
}
