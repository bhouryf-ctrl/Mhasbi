<?php

namespace App\Service\Reading;

/** Le service de lecture n'a pas pu lire le document : il sera saisi à la main. */
final class ReadingFailed extends \RuntimeException
{
}
