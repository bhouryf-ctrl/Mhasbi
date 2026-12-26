<?php

namespace App\Service\Reading;

/** Lecture d'un plan de salle : seule l'image est envoyée. */
interface FloorPlanReader
{
    /**
     * @return array{width: int, height: int, data: array<string, mixed>} taille de l'image et réponse brute, à vérifier (voir FloorPlanProposal)
     *
     * @throws ReadingFailed
     */
    public function readFloorPlan(string $image): array;
}
