<?php

namespace App\Service\Summary;

use App\Entity\Cafe;

/**
 * Remises partenaires d'une journée, pour le résumé du soir et le briefing.
 * Rien tant que l'établissement n'a pas de partenaires.
 */
class PartnerDiscounts
{
    /** @return array{discount: int, count: int}|null */
    public function forDay(Cafe $cafe, \DateTimeImmutable $day): ?array
    {
        return null;
    }
}
