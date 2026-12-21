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

    /**
     * Carte d'identité tunisienne (recto, et verso si fourni).
     *
     * @param list<string> $images
     *
     * @throws ReadingFailed si aucun service de lecture n'est branché
     */
    public function readIdCard(array $images): IdCardReading;
}
