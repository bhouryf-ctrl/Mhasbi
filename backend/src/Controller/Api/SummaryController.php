<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Service\Summary\DailySummary;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\Routing\Attribute\Route;

/**
 * Résumé d'une journée (par défaut aujourd'hui), avec le texte prêt à partager.
 */
final class SummaryController extends ApiController
{
    #[Route('/api/summary', methods: ['GET'])]
    public function day(Request $request, DailySummary $summary): JsonResponse
    {
        $day = Payload::fromArray($request->query->all())->date('date') ?? new \DateTimeImmutable('today');

        return $this->json($summary->build($this->cafe(), $day));
    }
}
