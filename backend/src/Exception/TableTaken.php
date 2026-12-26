<?php

namespace App\Exception;

/** Table déjà gardée par une autre réservation : le message nomme son client, il reste à l'équipe. */
final class TableTaken extends BusinessRuleException
{
}
