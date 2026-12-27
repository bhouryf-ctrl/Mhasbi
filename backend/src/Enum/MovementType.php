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
    /** Stock de départ : ce que l'établissement avait déjà quand il a commencé à suivre ce produit. Ni un gain, ni un achat. */
    case Opening = 'opening';
}
