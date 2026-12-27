<?php

namespace App\Controller\Api;

use App\Entity\CashClosure;
use App\Enum\DocumentStatus;
use App\Exception\BusinessRuleException;
use App\Service\Analytics\SalesAnalytics;
use App\Service\Analytics\SalesHistoryImport;
use App\Service\Analytics\SalesReport;
use App\Service\Analytics\SalesSeasons;
use App\Service\Analytics\SalesTable;
use App\Service\Analytics\ServerSales;
use App\Service\Analytics\StockImport;
use App\Service\Analytics\TeamReport;
use Symfony\Component\HttpFoundation\File\UploadedFile;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\HttpFoundation\Response;
use Symfony\Component\Routing\Attribute\Route;

/** Espace « Analyses » : ventes par produit sur un an, tendances et objectifs du jour (gérant et propriétaire). */
#[Route('/api/analytics')]
final class AnalyticsController extends ApiController
{
    /** ?date=Y-m-d : journée des objectifs (aujourd'hui par défaut). */
    #[Route('/sales', methods: ['GET'])]
    public function sales(Request $request, SalesAnalytics $analytics): JsonResponse
    {
        $date = \DateTimeImmutable::createFromFormat('!Y-m-d', (string) $request->query->get('date')) ?: $this->referenceDay();

        return $this->json(['asOf' => $date->format('Y-m-d')] + $analytics->analyze($this->cafe(), $date));
    }

    /**
     * Comparer : period=day|week|month|year, date=AAAA-MM-JJ (dernier jour de vente par défaut),
     * against=previous (période d'avant, semaine d'avant pour un jour) | average (moyenne des 4 précédentes) | date (avec other=AAAA-MM-JJ).
     */
    #[Route('/compare', methods: ['GET'])]
    public function compare(Request $request, SalesReport $report): JsonResponse
    {
        $period = (string) $request->query->get('period', 'day');
        $against = (string) $request->query->get('against', 'previous');
        if (!\in_array($period, ['day', 'week', 'month', 'year'], true) || !\in_array($against, ['previous', 'average', 'date'], true)) {
            throw new BusinessRuleException(['Comparaison inconnue.']);
        }
        $asOf = $this->referenceDay();
        $date = \DateTimeImmutable::createFromFormat('!Y-m-d', (string) $request->query->get('date')) ?: $asOf;
        $other = \DateTimeImmutable::createFromFormat('!Y-m-d', (string) $request->query->get('other')) ?: null;
        if ('date' === $against && null === $other) {
            throw new BusinessRuleException(['Choisissez la date à comparer.']);
        }

        return $this->json(['asOf' => $asOf->format('Y-m-d')] + $report->compare($this->cafe(), $period, $date, $against, $other));
    }

    /** Pistes chiffrées pour vendre plus, jusqu'au dernier jour de vente. */
    /** Ventes par type (catégorie) et par saison sur les 12 derniers mois. */
    #[Route('/seasons', methods: ['GET'])]
    public function seasons(SalesSeasons $seasons): JsonResponse
    {
        $day = $this->referenceDay();

        return $this->json(['asOf' => $day->format('Y-m-d')] + $seasons->analyze($this->cafe(), $day));
    }

    /** Marge par plat et matrice de la carte (popularité × marge) sur les ?days= derniers jours (90 par défaut). */
    #[Route('/menu-matrix', methods: ['GET'])]
    public function menuMatrix(Request $request, \App\Service\Analytics\MenuMatrix $matrix): JsonResponse
    {
        $user = $this->getUser();
        if ($user instanceof \App\Entity\User && !$this->cafe()->showsMoneyTo($user)) {
            throw $this->createAccessDeniedException('Les marges sont réservées à ceux qui voient les montants.');
        }
        $days = max(7, min(365, (int) $request->query->get('days', 90)));

        return $this->json($matrix->build($this->cafe(), $this->referenceDay(), $days));
    }

    /** « Que faire cette semaine » : au plus 3 décisions chiffrées (prix, carte, fuite, charge), pour ceux qui voient l'argent. */
    #[Route('/decisions', methods: ['GET'])]
    public function decisions(\App\Service\Analytics\WeeklyDecisions $decisions): JsonResponse
    {
        $user = $this->getUser();
        if ($user instanceof \App\Entity\User && !$this->cafe()->showsMoneyTo($user)) {
            throw $this->createAccessDeniedException('Les décisions chiffrées sont réservées à ceux qui voient les montants.');
        }

        $out = $decisions->build($this->cafe(), $this->referenceDay(), $this->cafe()->hasFeature(\App\Enum\Feature::LeakControl));
        $choices = $this->em->getRepository(\App\Entity\DecisionChoice::class)->findBy(['cafe' => $this->cafe()], ['decidedAt' => 'DESC'], 30);
        $answered = array_map(static fn ($c) => $c->getDecisionKey(), $choices);
        $out['decisions'] = \array_slice(array_values(array_filter($out['decisions'], static fn ($d) => !\in_array($d['key'], $answered, true))), 0, 3);
        $out['answered'] = array_map(static fn ($c) => [
            'key' => $c->getDecisionKey(), 'status' => $c->getStatus(), 'title' => $c->getTitle(),
            'decidedBy' => $c->getDecidedBy(), 'decidedAt' => $c->getDecidedAt()->format(\DATE_ATOM),
        ], \array_slice($choices, 0, 10));

        return $this->json($out);
    }

    /** Répondre à une décision proposée : { key, status: confirmed|dismissed, title }. */
    #[Route('/decisions', methods: ['POST'])]
    public function decide(Request $request): JsonResponse
    {
        $user = $this->getUser();
        if ($user instanceof \App\Entity\User && !$this->cafe()->showsMoneyTo($user)) {
            throw $this->createAccessDeniedException('Les décisions chiffrées sont réservées à ceux qui voient les montants.');
        }
        $in = \App\Api\Payload::fromRequest($request);
        $key = $in->requiredString('key', 120);
        $status = $in->requiredString('status', 10);
        if (!\in_array($status, \App\Entity\DecisionChoice::STATUSES, true)) {
            throw new \App\Exception\BusinessRuleException(['Réponse attendue : confirmed ou dismissed.']);
        }
        $repo = $this->em->getRepository(\App\Entity\DecisionChoice::class);
        if (null === $repo->findOneBy(['cafe' => $this->cafe(), 'decisionKey' => $key])) {
            $this->em->persist(new \App\Entity\DecisionChoice($this->cafe(), $key, $status, $in->requiredString('title', 200), $user instanceof \App\Entity\User ? $user->getDisplayName() : ''));
            $this->em->flush();
        }

        return $this->json(['key' => $key, 'status' => $status]);
    }

    /** Équipe et marge : coût des produits plus équipe par semaine, ventes par heure travaillée, ventes prévues. */
    #[Route('/team', methods: ['GET'])]
    public function team(TeamReport $report): JsonResponse
    {
        return $this->json($report->build($this->cafe(), $this->cafe()->businessDay(), $this->isGranted('ROLE_OWNER')));
    }

    /** Prochains jours : ?days=7 (jours montrés), ?cover=1|3|7 (jours de stock à tenir) ; objectif, plats à préparer et équipe de chaque jour, puis ce qui va manquer en stock. */
    #[Route('/forecast', methods: ['GET'])]
    public function forecast(Request $request, \App\Service\Analytics\ComingDays $coming): JsonResponse
    {
        return $this->json($coming->build($this->cafe(), $this->cafe()->businessDay(), max(1, min(30, $request->query->getInt('days', 7))), max(1, min(30, $request->query->getInt('cover', 1)))));
    }

    /** Objectif d'un jour à venir : { date, revenueTarget } ; revenueTarget null revient à la prévision. */
    #[Route('/forecast/goal', methods: ['PUT'])]
    public function forecastGoal(Request $request, \App\Service\Analytics\ComingDays $coming): JsonResponse
    {
        $in = \App\Api\Payload::fromRequest($request);
        $today = $this->cafe()->businessDay();
        $day = $in->date('date');
        if (null === $day || $day->format('Y-m-d') < $today->format('Y-m-d') || $day > $today->modify('+60 days')) {
            throw new BusinessRuleException(['Choisissez un jour entre aujourd\'hui et dans 60 jours.']);
        }
        $revenue = $in->int('revenueTarget');
        if (null !== $revenue && ($revenue <= 0 || $revenue > 1_000_000_000)) {
            throw new BusinessRuleException(['Objectif invalide.']);
        }
        $user = $this->getUser();
        $coming->setGoal($this->cafe(), $day, $revenue, $user instanceof \App\Entity\User ? $user->getDisplayName() : '', $today);

        return $this->json(['date' => $day->format('Y-m-d'), 'revenueTarget' => $revenue]);
    }

    /** Ventes par serveur, d'après les tables affectées : period=day|week|month, date=AAAA-MM-JJ (aujourd'hui par défaut). */
    #[Route('/servers', methods: ['GET'])]
    public function servers(Request $request, ServerSales $sales): JsonResponse
    {
        $user = $this->getUser();
        if ($user instanceof \App\Entity\User && !$this->cafe()->showsMoneyTo($user)) {
            throw $this->createAccessDeniedException('Les ventes par serveur sont réservées à ceux qui voient les montants.');
        }
        $period = (string) $request->query->get('period', 'day');
        if (!\in_array($period, ['day', 'week', 'month'], true)) {
            throw new BusinessRuleException(['Période attendue : day, week ou month.']);
        }
        $today = $this->cafe()->businessDay();
        $date = \DateTimeImmutable::createFromFormat('!Y-m-d', (string) $request->query->get('date')) ?: $today;

        return $this->json($sales->build($this->cafe(), $period, $date, $today));
    }

    /** Calendrier tunisien (Ramadan, Aïd, fériés, vacances) : effet sur les ventes et comparaison avec l'an dernier. */
    #[Route('/calendar', methods: ['GET'])]
    public function calendar(\App\Service\Analytics\TunisianCalendar $calendar): JsonResponse
    {
        return $this->json($calendar->analyze($this->cafe(), new \DateTimeImmutable('today')));
    }

    #[Route('/levers', methods: ['GET'])]
    public function levers(SalesReport $report): JsonResponse
    {
        return $this->json($report->levers($this->cafe(), $this->referenceDay()));
    }

    /**
     * Jour de référence des analyses : aujourd'hui, ou le dernier jour de vente enregistré quand rien n'a été vendu
     * depuis plus d'un mois (historique importé d'une année passée, établissement fermé), pour ne pas montrer un écran vide.
     */
    private function referenceDay(): \DateTimeImmutable
    {
        $today = new \DateTimeImmutable('today');
        $last = $this->em->createQueryBuilder()->select('MAX(c.businessDate)')->from(CashClosure::class, 'c')
            ->where('c.cafe = :cafe AND c.status != :reading')->setParameter('cafe', $this->cafe())->setParameter('reading', DocumentStatus::Reading)
            ->getQuery()->getSingleScalarResult();
        if (null === $last) {
            return $today;
        }
        $last = new \DateTimeImmutable(substr((string) $last, 0, 10));

        return $last < $today->modify('-31 days') ? $last : $today;
    }

    /**
     * Tableau des ventes par produit : view=month (month=AAAA-MM), view=year, ou view=weekday (weekday=1 à 7) ;
     * format=csv pour l'ouvrir dans Excel.
     */
    #[Route('/table', methods: ['GET'])]
    public function table(Request $request, SalesTable $tables): Response
    {
        $view = (string) $request->query->get('view', 'month');
        if (!\in_array($view, ['month', 'year', 'weekday'], true)) {
            throw new BusinessRuleException(['Vue inconnue.']);
        }
        $weekday = $request->query->has('weekday') ? $request->query->getInt('weekday') : null;
        $table = ['asOf' => ($day = $this->referenceDay())->format('Y-m-d')] + $tables->table($this->cafe(), $view, $day, $request->query->get('month') ? (string) $request->query->get('month') : null, $weekday);
        if ('csv' !== $request->query->get('format')) {
            return $this->json($table);
        }
        $response = new Response($tables->csv($table, $this->cafe()));
        $response->headers->set('Content-Type', 'text/csv; charset=UTF-8');
        $response->headers->set('Content-Disposition', 'attachment; filename="mhasbi-ventes.csv"');

        return $response;
    }

    /**
     * Import d'un historique de ventes (fichier « file » : .xlsx ou .csv, colonnes Date, Produit, Catégorie, Quantité, Prix TTC).
     * Réservé au propriétaire.
     */
    #[Route('/import', methods: ['POST'])]
    public function import(Request $request, SalesHistoryImport $import): JsonResponse
    {
        $file = $request->files->get('file');
        if (!$file instanceof UploadedFile || !$file->isValid()) {
            throw new BusinessRuleException(['Choisissez un fichier Excel (.xlsx) ou .csv.']);
        }
        $name = strtolower((string) $file->getClientOriginalName());
        if (!str_ends_with($name, '.xlsx') && !str_ends_with($name, '.csv')) {
            throw new BusinessRuleException(['Formats acceptés : Excel (.xlsx) ou .csv.']);
        }
        set_time_limit(300);

        return $this->json($import->import($this->cafe(), $file->getPathname(), $name), 201);
    }

    /**
     * Import du stock et des recettes (fichier « file » : .xlsx ou .csv, colonnes Produit, Unité, Stock, Prix d'achat,
     * Seuil, Fournisseur, Article vendu, Quantité par vente). Réservé au propriétaire.
     */
    #[Route('/stock-import', methods: ['POST'])]
    public function stockImport(Request $request, StockImport $import): JsonResponse
    {
        $file = $request->files->get('file');
        if (!$file instanceof UploadedFile || !$file->isValid()) {
            throw new BusinessRuleException(['Choisissez un fichier Excel (.xlsx) ou .csv.']);
        }
        $name = strtolower((string) $file->getClientOriginalName());
        if (!str_ends_with($name, '.xlsx') && !str_ends_with($name, '.csv')) {
            throw new BusinessRuleException(['Formats acceptés : Excel (.xlsx) ou .csv.']);
        }
        set_time_limit(300);

        return $this->json($import->import($this->cafe(), $file->getPathname(), $name), 201);
    }
}
