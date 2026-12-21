<?php

namespace App\Service\Reading;

/**
 * Lecteur par défaut tant qu'aucun service n'est branché : ne lit rien,
 * le document passe directement en vérification et le gérant saisit les lignes.
 */
final class ManualEntryReader implements DocumentReader
{
    public function readInvoice(array $images): InvoiceReading
    {
        return new InvoiceReading();
    }

    public function readClosure(array $images): ClosureReading
    {
        return new ClosureReading();
    }

    public function readIdCard(array $images): IdCardReading
    {
        throw new ReadingFailed('La lecture des photos n\'est pas activée sur ce serveur : remplissez le formulaire à la main.');
    }
}
