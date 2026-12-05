<?php

namespace App\Enum;

/**
 * Nature d'une facture fournisseur scannée.
 */
enum InvoiceKind: string
{
    /** Marchandises : les lignes entrent en stock. */
    case Goods = 'goods';
    /** Frais généraux (électricité, eau, internet…) : aucune entrée en stock. */
    case Overhead = 'overhead';
}
