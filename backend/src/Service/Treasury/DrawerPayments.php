<?php

namespace App\Service\Treasury;

use App\Entity\Cafe;
use App\Entity\CashClosure;
use App\Service\Register\DayState;
use App\Service\Register\ServiceDrawer;

/** Tiroir du jour, pour payer une facture avec ses espèces. La sortie elle-même est tenue par DayOuts. */
final class DrawerPayments
{
    public function __construct(private readonly DayState $state)
    {
    }

    /**
     * Ouvert tant qu'il n'est pas compté ; montant null si les ventes du jour ne sont pas encore connues.
     * Le montant est celui attendu à la clôture de la journée.
     *
     * @return array{open: bool, available: ?int}
     */
    public function drawer(Cafe $cafe, \DateTimeImmutable $day): array
    {
        if (null !== $this->state->closing($cafe, $day)) {
            return ['open' => false, 'available' => null];
        }
        $closures = $this->state->closures($cafe, $day);
        $waiting = array_filter(ServiceDrawer::drawers($closures), static fn (CashClosure $c) => null === $c->getCountedCash());
        if ([] === $waiting) {
            return ['open' => [] === $closures, 'available' => null];
        }
        foreach ($closures as $c) {
            // Ticket pas encore lu : ses espèces ne sont pas connues
            if (null === $c->getCountedCash() && null === $c->getCountedWith() && null === $c->getExpectedCash()) {
                return ['open' => true, 'available' => null];
            }
        }
        $open = array_filter($this->state->drawers($cafe, $day, $closures), static fn (array $d) => null === $d['counted']);

        return ['open' => true, 'available' => max(0, (int) array_sum(array_column($open, 'expected')))];
    }
}
