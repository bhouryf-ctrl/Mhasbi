<?php

namespace App\Controller\Api;

use App\Exception\BusinessRuleException;
use App\Service\Summary\DayReport;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\Routing\Attribute\Route;

/** « Ma journée » : ventes par article et dépenses d'un jour. */
final class DayController extends ApiController
{
    #[Route('/api/day', methods: ['GET'])]
    public function day(Request $request, DayReport $report): JsonResponse
    {
        $param = $request->query->get('date');
        $date = null === $param ? new \DateTimeImmutable('today') : \DateTimeImmutable::createFromFormat('!Y-m-d', (string) $param);
        // « 2026-02-30 » serait lu comme le 2 mars : on refuse
        if (false === $date || (null !== $param && $date->format('Y-m-d') !== $param)) {
            throw new BusinessRuleException(['Date illisible : utilisez le format AAAA-MM-JJ.']);
        }

        return $this->json($report->build($this->cafe(), $date));
    }
}
