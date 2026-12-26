<?php

namespace App\Exception;

use App\Entity\Cafe;
use Symfony\Component\HttpKernel\Exception\GoneHttpException;

/** Page de réservation d'un établissement dont l'activité ne prend pas de réservations : page simple, voir ClosedReservationsSubscriber. */
final class ReservationsNotOffered extends GoneHttpException
{
    public function __construct(public readonly Cafe $cafe)
    {
        parent::__construct('Cet établissement ne prend pas de réservations en ligne.');
    }
}
