<?php

namespace App\Service\Reading;

/**
 * Valeur lue sur un document, avec la confiance du service de lecture (0 à 1).
 *
 * @template T
 */
final class ReadField
{
    /** @param T $value */
    public function __construct(
        public readonly mixed $value,
        public readonly float $confidence = 1.0,
    ) {
    }
}
