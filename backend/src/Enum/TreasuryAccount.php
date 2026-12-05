<?php

namespace App\Enum;

enum TreasuryAccount: string
{
    case Cash = 'cash';
    case Bank = 'bank';

    public function label(): string
    {
        return self::Cash === $this ? 'Caisse' : 'Banque';
    }
}
