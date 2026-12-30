<?php

namespace App\Service\Reading;

/** Lecteur qui s'aide de la carte : quantité × prix de l'article doit donner le montant du ticket. */
interface ReadsWithMenu
{
    /**
     * @param list<string>       $images
     * @param array<string, int> $menu   nom de l'article → prix de vente en millimes
     */
    public function readClosureWithMenu(array $images, array $menu): ClosureReading;
}
