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
        if (false === $date) {
            throw new BusinessRuleException(['Date illisible : utilisez le format AAAA-MM-JJ.']);
        }

        return $this->json($report->build($this->cafe(), $date));
    }
}
