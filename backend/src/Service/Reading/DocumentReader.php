<?php

namespace App\Service\Reading;

/**
 * Service de lecture des documents (IA de vision ou service spécialisé factures).
 * Le service retenu sera choisi après le test comparatif sur les documents du café pilote ;
 * chaque candidat implémente cette interface.
 */
interface DocumentReader
{
    /** @param list<string> $images contenus binaires des pages, dans l'ordre */
    public function readInvoice(array $images): InvoiceReading;

    /** @param list<string> $images */
    public function readClosure(array $images): ClosureReading;
}
