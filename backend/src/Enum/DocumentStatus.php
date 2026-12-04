<?php

namespace App\Enum;

/**
 * Cycle de vie d'un document scanné (facture ou bordereau).
 */
enum DocumentStatus: string
{
    /** Images reçues, lecture automatique en cours. */
    case Reading = 'reading';
    /** Lecture terminée, en attente de vérification par le gérant. */
    case ToVerify = 'to_verify';
    /** Validé : le stock a été mis à jour. */
    case Validated = 'validated';
}
