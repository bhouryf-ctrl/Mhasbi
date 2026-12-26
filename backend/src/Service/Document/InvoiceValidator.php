<?php

namespace App\Service\Document;

use App\Entity\Invoice;
use App\Entity\SupplierMapping;
use App\Enum\DocumentStatus;
use App\Exception\BusinessRuleException;
use App\Repository\InvoiceRepository;
use App\Repository\SupplierMappingRepository;
use App\Entity\StockMovement;
use App\Service\Stock\StockLedger;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Validation d'une facture par le gérant : contrôle, entrée en stock, apprentissage.
 * Aucune facture n'entre dans le stock sans passer par ici.
 */
final class InvoiceValidator
{
    public function __construct(
        private readonly InvoiceRepository $invoices,
        private readonly SupplierMappingRepository $mappings,
        private readonly StockLedger $ledger,
        private readonly EntityManagerInterface $em,
        private readonly \App\Service\Accounting\DeclaredMonths $declared,
        private readonly \App\Service\Stock\PurchaseOrders $orders,
    ) {
    }

    public function validate(Invoice $invoice): void
    {
        $this->declared->assertOpen($invoice->getCafe(), $invoice->getIssuedOn(), 'cette facture');
        $this->assertValidatable($invoice);

        $this->em->wrapInTransaction(function () use ($invoice): void {
            $invoice->settleIfCovered();
            $this->orders->follow($invoice, true);
            if ($invoice->isOverhead()) {
                // Frais généraux : aucun mouvement de stock, la facture va au journal des achats.
                $invoice->setStatus(DocumentStatus::Validated);

                return;
            }
            $supplier = $invoice->getSupplier();
            foreach ($invoice->getLines() as $line) {
                if (!$line->isTracked()) {
                    continue;
                }
                $product = $line->getProduct();
                $conversion = $line->getConversion();
                \assert(null !== $product && null !== $conversion && null !== $supplier);

                $this->ledger->purchase($product, $line->getBaseQuantity(), $line->getTotal(), $invoice->getIssuedOn(), $invoice);

                $mapping = $this->mappings->findFor($supplier, $line->getDesignation());
                if (null === $mapping) {
                    $this->em->persist(new SupplierMapping($supplier, $line->getDesignation(), $product, $conversion));
                } else {
                    $mapping->update($product, $conversion);
                }
            }
            $invoice->setStatus(DocumentStatus::Validated);
        });
    }

    /**
     * Réouverture pour correction : les mouvements de stock du document sont défaits
     * et il repasse « à vérifier ». Il faudra le valider à nouveau.
     */
    public function reopen(Invoice $invoice): void
    {
        $this->declared->assertOpen($invoice->getCafe(), $invoice->getIssuedOn(), 'cette facture');
        if (!$invoice->isValidated()) {
            throw new BusinessRuleException(['Cette facture n\'est pas validée.']);
        }

        $this->em->wrapInTransaction(function () use ($invoice): void {
            foreach ($this->em->getRepository(StockMovement::class)->findBy(['invoice' => $invoice]) as $movement) {
                $this->ledger->cancel($movement);
            }
            $this->orders->follow($invoice, false);
            // Paiements notés un par un : ils restent, et la facture corrigée dira s'ils la couvrent encore
            if (!$invoice->getPayments()->isEmpty() && 0 === $invoice->getSettledRest()) {
                $invoice->markUnpaid();
            }
            $invoice->setStatus(DocumentStatus::ToVerify);
        });
    }

    private function assertValidatable(Invoice $invoice): void
    {
        $errors = [];
        if (DocumentStatus::ToVerify !== $invoice->getStatus()) {
            $errors[] = $invoice->isValidated()
                ? 'Cette facture est déjà validée.'
                : 'La lecture de cette facture n\'est pas terminée.';
        }
        if (null === $invoice->getSupplier()) {
            $errors[] = 'Choisissez le fournisseur.';
        }
        if (null === $invoice->getNumber() || '' === $invoice->getNumber()) {
            $errors[] = 'Indiquez le numéro de facture.';
        }
        foreach ([$invoice->getTotalExclTax(), $invoice->getTotalTax(), $invoice->getTotalInclTax(), $invoice->getStampDuty()] as $amount) {
            if (null !== $amount && $amount < 0) {
                $errors[] = 'Les totaux de la facture ne peuvent pas être négatifs.';
                break;
            }
        }
        if (null === $invoice->getIssuedOn()) {
            $errors[] = 'Indiquez la date de la facture.';
        }
        if ($invoice->isOverhead()) {
            if (null === $invoice->getCategory()) {
                $errors[] = 'Choisissez la catégorie de charge (électricité, eau…).';
            }
            if (null === $invoice->getTotalInclTax() || $invoice->getTotalInclTax() <= 0) {
                $errors[] = 'Indiquez le total TTC de la facture.';
            }
        } elseif ($invoice->getLines()->isEmpty()) {
            $errors[] = 'La facture n\'a aucune ligne.';
        }
        foreach ($invoice->isOverhead() ? [] : $invoice->getLines() as $i => $line) {
            if (!$line->isTracked()) {
                // Ligne hors stock : seulement son montant
            } elseif (null === $line->getProduct() || null === $line->getConversion() || $line->getConversion() <= 0) {
                $errors[] = sprintf('Ligne %d (« %s ») : associez un produit et sa conversion.', $i + 1, $line->getDesignation());
            } elseif ($line->getBaseQuantity() <= 0) {
                $errors[] = sprintf('Ligne %d (« %s ») : la quantité doit être positive.', $i + 1, $line->getDesignation());
            }
            if ($line->getTotal() < 0 || $line->getUnitPrice() < 0) {
                $errors[] = sprintf('Ligne %d (« %s ») : le montant ne peut pas être négatif.', $i + 1, $line->getDesignation());
            }
        }
        if ($invoice->getPaymentsTotal() > $invoice->getAmountToPay()) {
            $errors[] = sprintf('%s déjà payés sur cette facture : le total ne peut pas être plus bas. Annulez d\'abord un paiement.', \App\Service\Money::format($invoice->getPaymentsTotal()));
        }
        if ([] === $errors && null !== $duplicate = $this->invoices->findDuplicate($invoice)) {
            $errors[] = sprintf(
                'Doublon : la facture n° %s de %s est déjà enregistrée (validée le %s).',
                $invoice->getNumber(),
                $invoice->getSupplier()->getName(),
                $duplicate->getValidatedAt()?->format('d/m/Y') ?? '?',
            );
        }
        if ([] !== $errors) {
            throw new BusinessRuleException($errors);
        }
    }
}
