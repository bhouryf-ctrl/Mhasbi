<?php

namespace App\Service\Document;

use App\Entity\CashClosure;
use App\Entity\Invoice;
use App\Service\Money;

/**
 * Contrôles de cohérence automatiques et champs de faible confiance.
 * Seuls les points renvoyés ici sont montrés au gérant ; le reste est pré-validé.
 */
final class DocumentChecker
{
    /** En dessous de cette confiance, un champ lu est signalé. */
    public const CONFIDENCE_THRESHOLD = 0.85;

    /** @return list<Issue> */
    public function checkInvoice(Invoice $invoice): array
    {
        $issues = [];
        foreach ($invoice->getConfidence() as $field => $confidence) {
            if ($confidence < self::CONFIDENCE_THRESHOLD) {
                $issues[] = new Issue($field, 'Lecture incertaine, à vérifier.');
            }
        }
        if (null === $invoice->getSupplier()) {
            $issues[] = new Issue('supplier', 'Fournisseur à choisir.');
        }
        if (null === $invoice->getNumber() || '' === $invoice->getNumber()) {
            $issues[] = new Issue('number', 'Numéro de facture manquant.');
        }
        if (null === $invoice->getIssuedOn()) {
            $issues[] = new Issue('issuedOn', 'Date de facture manquante.');
        }

        $sum = 0;
        foreach ($invoice->getLines() as $i => $line) {
            $sum += $line->getTotal();
            foreach ($line->getConfidence() as $field => $confidence) {
                if ($confidence < self::CONFIDENCE_THRESHOLD) {
                    $issues[] = new Issue("lines.$i.$field", 'Lecture incertaine, à vérifier.');
                }
            }
            $expected = (int) round($line->getQuantity() * $line->getUnitPrice());
            if (!self::close($expected, $line->getTotal())) {
                $issues[] = new Issue("lines.$i.total", sprintf(
                    'Quantité × prix = %s, mais le total lu est %s.',
                    Money::format($expected),
                    Money::format($line->getTotal()),
                ));
            }
            if (null === $line->getProduct() || null === $line->getConversion()) {
                $issues[] = new Issue("lines.$i.product", 'Produit à associer à cette désignation.');
            }
        }

        if (null !== $invoice->getTotalExclTax() && !$invoice->getLines()->isEmpty() && !self::close($sum, $invoice->getTotalExclTax())) {
            $issues[] = new Issue('totalExclTax', sprintf(
                'La somme des lignes (%s) ne correspond pas au total HT (%s).',
                Money::format($sum),
                Money::format($invoice->getTotalExclTax()),
            ));
        }
        if (null !== $invoice->getTotalExclTax() && null !== $invoice->getTotalTax() && null !== $invoice->getTotalInclTax()) {
            $computed = $invoice->getTotalExclTax() + $invoice->getTotalTax() + $invoice->getStampDuty();
            if (!self::close($computed, $invoice->getTotalInclTax())) {
                $issues[] = new Issue('totalInclTax', sprintf(
                    'HT + TVA + timbre = %s, mais le TTC lu est %s.',
                    Money::format($computed),
                    Money::format($invoice->getTotalInclTax()),
                ));
            }
        }

        return $issues;
    }

    /** @return list<Issue> */
    public function checkClosure(CashClosure $closure): array
    {
        $issues = [];
        if (null === $closure->getBusinessDate()) {
            $issues[] = new Issue('businessDate', 'Date de clôture manquante.');
        }

        $sum = 0;
        $allAmounts = true;
        foreach ($closure->getLines() as $i => $line) {
            foreach ($line->getConfidence() as $field => $confidence) {
                if ($confidence < self::CONFIDENCE_THRESHOLD) {
                    $issues[] = new Issue("lines.$i.$field", 'Lecture incertaine, à vérifier.');
                }
            }
            if (null === $line->getArticle()) {
                $issues[] = new Issue("lines.$i.article", sprintf('« %s » : article à associer.', $line->getLabel()));
            } elseif (!$line->getArticle()->hasRecipe()) {
                $issues[] = new Issue("lines.$i.article", sprintf('« %s » n\'a pas de fiche recette.', $line->getArticle()->getName()));
            }
            if (null === $line->getAmount()) {
                $allAmounts = false;
            } else {
                $sum += $line->getAmount();
            }
        }

        if ($allAmounts && null !== $closure->getTotalCollected() && !$closure->getLines()->isEmpty() && !self::close($sum, $closure->getTotalCollected())) {
            $issues[] = new Issue('totalCollected', sprintf(
                'La somme des ventes (%s) ne correspond pas au total encaissé (%s).',
                Money::format($sum),
                Money::format($closure->getTotalCollected()),
            ));
        }
        if (null !== $closure->getTotalCollected() && null !== $closure->getCashAmount() && null !== $closure->getCardAmount()
            && !self::close($closure->getCashAmount() + $closure->getCardAmount(), $closure->getTotalCollected())) {
            $issues[] = new Issue('cashAmount', 'Espèces + carte ne correspondent pas au total encaissé.');
        }

        return $issues;
    }

    /** Écart toléré : arrondis de 10 millimes ou 0,5 %. */
    private static function close(int $a, int $b): bool
    {
        return abs($a - $b) <= max(10, (int) round(abs($b) * 0.005));
    }
}
