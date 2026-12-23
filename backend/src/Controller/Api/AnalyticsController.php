<?php

namespace App\Controller\Api;

use App\Exception\BusinessRuleException;
use App\Service\Analytics\SalesAnalytics;
use App\Service\Analytics\SalesHistoryImport;
use App\Service\Analytics\StockImport;
use Symfony\Component\HttpFoundation\File\UploadedFile;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\Routing\Attribute\Route;

/** Espace « Analyses » : ventes par produit sur un an, tendances et objectifs du jour (gérant et propriétaire). */
#[Route('/api/analytics')]
final class AnalyticsController extends ApiController
{
    /** ?date=Y-m-d : journée des objectifs (aujourd'hui par défaut). */
    #[Route('/sales', methods: ['GET'])]
    public function sales(Request $request, SalesAnalytics $analytics): JsonResponse
    {
        $date = \DateTimeImmutable::createFromFormat('!Y-m-d', (string) $request->query->get('date')) ?: new \DateTimeImmutable('today');

        return $this->json($analytics->analyze($this->cafe(), $date));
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
