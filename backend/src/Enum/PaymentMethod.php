<?php

namespace App\Enum;

enum PaymentMethod: string
{
    case Cash = 'cash';
    case BankTransfer = 'transfer';
    case Card = 'card';
    case Cheque = 'cheque';

    public function label(): string
    {
        return match ($this) {
            self::Cash => 'Espèces',
            self::BankTransfer => 'Virement',
            self::Card => 'Carte',
            self::Cheque => 'Chèque',
        };
    }

    /** Compte de trésorerie touché par un règlement de ce type. */
    public function account(): TreasuryAccount
    {
        return self::Cash === $this ? TreasuryAccount::Cash : TreasuryAccount::Bank;
    }
}
