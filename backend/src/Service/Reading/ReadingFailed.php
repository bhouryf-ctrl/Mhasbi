<?php

namespace App\Service\Reading;

/** Le service de lecture n'a pas pu lire le document : il sera saisi à la main. */
final class ReadingFailed extends \RuntimeException
{
    /** Le document a trop de lignes pour une seule réponse : le relire tel quel échouerait encore */
    public bool $tooLong = false;

    public static function tooLong(string $message): self
    {
        $e = new self($message);
        $e->tooLong = true;

        return $e;
    }
}
