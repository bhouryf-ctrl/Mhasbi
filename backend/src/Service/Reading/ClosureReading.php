<?php

namespace App\Service\Reading;

/**
 * Résultat brut de la lecture d'un bordereau de clôture. Montants en millimes.
 */
final class ClosureReading
{
    /**
     * @param list<array{label: string, quantity: int, amount: ?int, confidence: float}> $lines
     */
    public function __construct(
        public readonly ?ReadField $businessDate = null,
        public readonly ?ReadField $totalCollected = null,
        public readonly ?ReadField $cashAmount = null,
        public readonly ?ReadField $cardAmount = null,
        public readonly array $lines = [],
        public readonly ?ReadField $ticketNumber = null,
        /** Heure d'impression, HH:MM : un ticket sorti après minuit porte la date du lendemain */
        public readonly ?ReadField $printedAt = null,
        /** Jetons payés pour cette lecture */
        public readonly int $inputTokens = 0,
        public readonly int $outputTokens = 0,
        /** @var list<array{int, int}> photos qui se suivent sans aucune ligne en commun (numéros de 1 à n) : un morceau manque peut-être */
        public readonly array $gaps = [],
    ) {
    }

    /** Rien n'a pu être lu sur la photo */
    public function isEmpty(): bool
    {
        return [] === $this->lines && null === $this->businessDate && null === $this->totalCollected && null === $this->cashAmount && null === $this->cardAmount;
    }
}
