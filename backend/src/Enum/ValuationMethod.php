<?php

namespace App\Enum;

/**
 * Méthode de valorisation des sorties de stock, choisie par café.
 */
enum ValuationMethod: string
{
    /** Premier entré, premier sorti : méthode par défaut. */
    case Fifo = 'fifo';
    /** Coût moyen unitaire pondéré, recalculé à chaque entrée. */
    case WeightedAverage = 'wavg';
    /** Dernier entré, premier sorti : analyse de gestion uniquement. */
    case Lifo = 'lifo';

    public function label(): string
    {
        return match ($this) {
            self::Fifo => 'PEPS (premier entré, premier sorti)',
            self::WeightedAverage => 'CMUP (coût moyen unitaire pondéré)',
            self::Lifo => 'DEPS (dernier entré, premier sorti)',
        };
    }

    /** DEPS n'est pas admis pour les comptes annuels : l'interface affiche un avertissement. */
    public function isAllowedForOfficialAccounts(): bool
    {
        return self::Lifo !== $this;
    }
}
