<?php

namespace App\Service\Reading;

/**
 * Résultat brut de la lecture d'une facture. Montants en millimes.
 */
final class InvoiceReading
{
    /**
     * @param list<array{designation: ReadField, quantity: ReadField, unit: ReadField, unitPrice: ReadField, total: ReadField}> $lines
     */
    public function __construct(
        public readonly ?ReadField $supplierName = null,
        public readonly ?ReadField $supplierTaxId = null,
        public readonly ?ReadField $number = null,
        public readonly ?ReadField $issuedOn = null,
        public readonly ?ReadField $totalExclTax = null,
        public readonly ?ReadField $totalTax = null,
        public readonly ?ReadField $stampDuty = null,
        public readonly ?ReadField $totalInclTax = null,
        public readonly array $lines = [],
    ) {
    }
}
