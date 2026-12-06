<?php

namespace App\Controller\Api;

use App\Exception\BusinessRuleException;
use App\Service\Stats\DashboardStats;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\Routing\Attribute\Route;

#[Route('/api')]
final class DashboardController extends ApiController
{
    /**
     * Tableau de bord : ?from=AAAA-MM-JJ&to=AAAA-MM-JJ. Par défaut, les 7 derniers jours, jusqu'à hier tant
     * que la clôture du jour n'est pas validée : sinon la semaine en cours aurait un jour de moins que la
     * précédente et afficherait une fausse baisse.
     */
    #[Route('/dashboard', methods: ['GET'])]
    public function dashboard(Request $request, DashboardStats $stats): JsonResponse
    {
        $to = self::date($request->query->get('to'));
        if (null === $to) {
            $today = new \DateTimeImmutable('today');
            $to = $stats->hasSales($this->cafe(), $today) ? $today : $today->modify('-1 day');
        }
        $from = self::date($request->query->get('from')) ?? $to->modify('-6 days');
        if ($from > $to) {
            throw new BusinessRuleException(['La date de début doit précéder la date de fin.']);
        }
        if ($from->diff($to)->days > 366) {
            throw new BusinessRuleException(['La période ne peut pas dépasser un an.']);
        }

        return $this->json($stats->summary($this->cafe(), $from, $to));
    }

    private static function date(mixed $value): ?\DateTimeImmutable
    {
        if (!\is_string($value) || '' === $value) {
            return null;
        }
        $date = \DateTimeImmutable::createFromFormat('!Y-m-d', $value);
        if (false === $date || $date->format('Y-m-d') !== $value) {
            throw new BusinessRuleException(['Date au format AAAA-MM-JJ attendue.']);
        }

        return $date;
    }
}
