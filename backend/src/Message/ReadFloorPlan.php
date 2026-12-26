<?php

namespace App\Message;

/** Tâche de fond : chercher les tables sur la photo d'un plan de salle. */
final class ReadFloorPlan
{
    public function __construct(public readonly int $id)
    {
    }
}
