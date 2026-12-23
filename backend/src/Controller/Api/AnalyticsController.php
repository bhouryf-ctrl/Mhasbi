<?php

namespace App\Controller\Api;

use App\Entity\CashClosure;
use App\Enum\DocumentStatus;
use App\Exception\BusinessRuleException;
use App\Service\Analytics\SalesAnalytics;
use App\Service\Analytics\SalesHistoryImport;
use App\Service\Analytics\SalesTable;
use App\Service\Analytics\StockImport;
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
        $response = new Response($tables->csv($table));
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
