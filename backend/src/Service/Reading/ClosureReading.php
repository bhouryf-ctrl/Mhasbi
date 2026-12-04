<?php

namespace App\Service\Reading;

/**
 * Résultat brut de la lecture d'un bordereau de clôture. Montants en millimes.
 */
final class ClosureReading
{
    /**
     * @param list<array{label: ReadField, quantity: ReadField, amount: ?ReadField}> $lines
     */
    public function __construct(
        public readonly ?ReadField $businessDate = null,
        public readonly ?ReadField $totalCollected = null,
        public readonly ?ReadField $cashAmount = null,
        public readonly ?ReadField $cardAmount = null,
        public readonly array $lines = [],
    ) {
    }
}
