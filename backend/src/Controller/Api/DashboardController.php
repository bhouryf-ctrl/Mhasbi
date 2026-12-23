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
     * Tableau de bord : ?from=AAAA-MM-JJ&to=AAAA-MM-JJ. Par défaut, les 7 derniers jours, aujourd'hui compris.
     * Tant que la journée n'est pas complète (tous les services clôturés), l'évolution en % est calculée sur
     * les 7 derniers jours complets : sinon la semaine afficherait une fausse baisse chaque après-midi.
     */
    #[Route('/dashboard', methods: ['GET'])]
    public function dashboard(Request $request, DashboardStats $stats): JsonResponse
    {
        $today = new \DateTimeImmutable('today');
        $to = self::date($request->query->get('to')) ?? $today;
        $from = self::date($request->query->get('from')) ?? $to->modify('-6 days');
        if ($from > $to) {
            throw new BusinessRuleException(['La date de début doit précéder la date de fin.']);
        }
        if ($from->diff($to)->days > 366) {
            throw new BusinessRuleException(['La période ne peut pas dépasser un an.']);
        }
        // Le gérant qui ne voit pas l'argent garde les ventes récentes (son travail), pas le chiffre de longues périodes
        $user = $this->getUser();
        if ($user instanceof \App\Entity\User && !$this->cafe()->showsMoneyTo($user) && ($from->diff($to)->days > 30 || $to->diff($today)->days > 31)) {
            throw new BusinessRuleException(['Le propriétaire n\'a pas ouvert les chiffres d\'argent au-delà d\'un mois.']);
        }

        $complete = $to < $today || $stats->hasSales($this->cafe(), $to);

        return $this->json($stats->summary($this->cafe(), $from, $to, $complete));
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
