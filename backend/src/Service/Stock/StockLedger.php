<?php

namespace App\Service\Stock;

use App\Entity\CashClosure;
use App\Entity\Invoice;
use App\Entity\Product;
use App\Entity\StockMovement;
use App\Api\Payload;
use App\Enum\MovementType;
use App\Exception\BusinessRuleException;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Point d'entrée unique pour modifier le stock : chaque changement passe par la
 * valorisation et laisse un mouvement dans l'historique.
 */
final class StockLedger
{
    public function __construct(
        private readonly StockValuator $valuator,
        private readonly EntityManagerInterface $em,
    ) {
    }

    /** Entrée par facture : $totalCost est le montant HT de la ligne, en millimes. */
    public function purchase(Product $product, int $quantity, int $totalCost, \DateTimeImmutable $date, ?Invoice $invoice = null): StockMovement
    {
        $lot = $this->valuator->receive($product, $quantity, $totalCost / $quantity, $date);
        if (null !== $lot) {
            $this->em->persist($lot);
        }

        return $this->record(new StockMovement($product, MovementType::Purchase, $quantity, $totalCost, $date))->setInvoice($invoice);
    }

    public function sale(Product $product, int $quantity, \DateTimeImmutable $date, ?CashClosure $closure = null): StockMovement
    {
        $value = $this->valuator->consume($product, $quantity, $product->getCafe()->getValuationMethod());

        return $this->record(new StockMovement($product, MovementType::Sale, -$quantity, -$value, $date))->setClosure($closure);
    }

    public function loss(Product $product, int $quantity, \DateTimeImmutable $date, string $reason): StockMovement
    {
        $value = $this->valuator->consume($product, $quantity, $product->getCafe()->getValuationMethod());

        return $this->record(new StockMovement($product, MovementType::Loss, -$quantity, -$value, $date, $reason));
    }

    /**
     * Ajuste le stock théorique à la quantité comptée lors d'un inventaire.
     * Renvoie null si aucun écart. Le premier comptage d'un produit jamais suivi est son stock de départ, pas un gain.
     */
    public function adjustTo(Product $product, int $counted, \DateTimeImmutable $date, string $reason = 'Inventaire'): ?StockMovement
    {
        $gap = $counted - $product->getQuantity();
        if (0 === $gap) {
            return null;
        }
        $type = $gap > 0 && $this->isUntracked($product) ? MovementType::Opening : MovementType::Inventory;

        if ($gap < 0) {
            $value = -$this->valuator->consume($product, -$gap, $product->getCafe()->getValuationMethod());
        } else {
            $unitCost = $product->getLastCost() > 0 ? $product->getLastCost() : $product->getAverageCost();
            $lot = $this->valuator->receive($product, $gap, $unitCost, $date);
            if (null !== $lot) {
                $this->em->persist($lot);
            }
            $value = (int) round($gap * $unitCost);
        }

        return $this->record(new StockMovement($product, $type, $gap, $value, $date, $reason));
    }

    /** Produit dont le stock n'a encore jamais bougé (un mouvement annulé ne compte pas) */
    private function isUntracked(Product $product): bool
    {
        return 0 === $product->getQuantity() && (null === $product->getId()
            || null === $this->em->getRepository(StockMovement::class)->findOneBy(['product' => $product, 'cancelled' => false]));
    }

    /**
     * Défait un mouvement (réouverture d'un document validé) : le stock et sa valeur
     * reviennent à leur état d'avant, et le mouvement disparaît de l'historique.
     */
    public function cancel(StockMovement $movement): void
    {
        $product = $movement->getProduct();
        $quantity = $movement->getQuantity();
        if ($quantity > 0) {
            $this->valuator->withdraw($product, $quantity, $movement->getValue() / $quantity, $movement->getOccurredOn());
        } elseif ($quantity < 0) {
            $this->putBack($movement);
        }
        $this->em->remove($movement);
    }

    /**
     * Annule une perte ou un écart d'inventaire noté par erreur : le stock revient, et l'historique garde
     * le mouvement et son inverse.
     */
    public function reverse(StockMovement $movement): StockMovement
    {
        $product = $movement->getProduct();
        $quantity = $movement->getQuantity();
        if ($quantity > 0) {
            $this->valuator->withdraw($product, $quantity, $movement->getValue() / $quantity, $movement->getOccurredOn());
        } elseif ($quantity < 0) {
            $this->putBack($movement);
        }

        return $this->record((new StockMovement($product, $movement->getType(), -$quantity, -$movement->getValue(), $movement->getOccurredOn(),
            mb_substr('Annulation · '.$movement->getReason(), 0, 255)))->reverses($movement));
    }

    /** Remet en stock ce qu'un mouvement a sorti, au même coût, sans changer le dernier prix d'achat. */
    private function putBack(StockMovement $movement): void
    {
        $product = $movement->getProduct();
        $lastCost = $product->getLastCost();
        $unitCost = 0 !== $movement->getValue() ? $movement->getValue() / $movement->getQuantity() : $product->getAverageCost();
        $lot = $this->valuator->receive($product, -$movement->getQuantity(), $unitCost, $movement->getOccurredOn());
        if (null !== $lot) {
            $this->em->persist($lot);
        }
        $product->setLastCost($lastCost);
    }

    private function record(StockMovement $movement): StockMovement
    {
        // Une faute de frappe (1 500 000 pièces) donnerait une valeur que la base ne peut pas enregistrer
        if (abs($movement->getQuantity()) > Payload::MAX_INT || abs($movement->getValue()) > Payload::MAX_INT) {
            throw new BusinessRuleException([sprintf('« %s » : quantité ou valeur trop grande, vérifiez la saisie.', $movement->getProduct()->getName())]);
        }
        $this->em->persist($movement);

        return $movement;
    }
}
