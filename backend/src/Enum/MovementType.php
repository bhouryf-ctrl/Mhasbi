<?php

namespace App\Enum;

enum MovementType: string
{
    /** Entrée par facture fournisseur. */
    case Purchase = 'purchase';
    /** Sortie par vente (clôture de caisse). */
    case Sale = 'sale';
    /** Perte ou casse déclarée. */
    case Loss = 'loss';
    /** Ajustement après inventaire. */
    case Inventory = 'inventory';
}
