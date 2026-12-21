<?php

namespace App\Service\Summary;

use App\Entity\Cafe;
use App\Enum\Feature;
use App\Service\Partners\Partners;

/**
 * Remises partenaires d'une journée, pour le résumé du soir et le briefing.
 * Rien tant que l'établissement n'a pas la formule ou n'a eu aucun passage.
 */
class PartnerDiscounts
{
    public function __construct(private readonly Partners $partners)
    {
    }

    /** @return array{discount: int, count: int}|null */
    public function forDay(Cafe $cafe, \DateTimeImmutable $day): ?array
    {
        if (!$cafe->hasFeature(Feature::Partners)) {
            return null;
        }
        $t = $this->partners->totals($cafe, $day, $day);

        return 0 === $t['count'] ? null : ['discount' => $t['discount'], 'count' => $t['count']];
    }
}
