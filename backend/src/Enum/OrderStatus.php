<?php

namespace App\Enum;

/**
 * Commande express passée depuis une table :
 * envoyée → validée (ticket, vente, stock) → servie ; ou refusée ; une commande validée peut être annulée.
 */
enum OrderStatus: string
{
    case Pending = 'pending';
    case Validated = 'validated';
    case Served = 'served';
    case Rejected = 'rejected';
    case Cancelled = 'cancelled';

    public function label(): string
    {
        return match ($this) {
            self::Pending => 'Envoyée',
            self::Validated => 'Acceptée, en préparation',
            self::Served => 'Servie',
            self::Rejected => 'Refusée',
            self::Cancelled => 'Annulée',
        };
    }
}
