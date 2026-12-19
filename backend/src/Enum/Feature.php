<?php

namespace App\Enum;

/**
 * Fonctionnalités qu'ouvre ou ferme l'éditeur de Mhasbi, établissement par établissement (back-office).
 * Le cœur (journée, documents, stock, carte, fournisseurs, tableau de bord) reste toujours ouvert.
 */
enum Feature: string
{
    case PhotoReading = 'photo_reading';
    case SalesCount = 'sales_count';
    case Planning = 'planning';
    case Handover = 'handover';
    case PurchaseOrder = 'purchase_order';
    case Treasury = 'treasury';
    case Payroll = 'payroll';
    case Exports = 'exports';
    case PublicMenu = 'public_menu';
    case ExpressOrder = 'express_order';

    public function label(): string
    {
        return match ($this) {
            self::PhotoReading => 'Lecture des photos',
            self::SalesCount => 'Comptage des ventes',
            self::Planning => 'Planning et présence',
            self::Handover => 'Passation de service',
            self::PurchaseOrder => 'Bon de commande',
            self::Treasury => 'Trésorerie et charges',
            self::Payroll => 'Paie',
            self::Exports => 'Export comptable',
            self::PublicMenu => 'Carte en ligne (QR code)',
            self::ExpressOrder => 'Commande express à table',
        };
    }

    public function description(): string
    {
        return match ($this) {
            self::PhotoReading => 'Les factures et les bordereaux pris en photo sont lus automatiquement.',
            self::SalesCount => 'Feuille de comptage des ventes par service, confiée au gérant ou à des employés.',
            self::Planning => 'Planning par poste, règles des services, présence et planning de chaque employé.',
            self::Handover => 'Contrôle des produits suivis (chicha, verres…) à chaque changement de service.',
            self::PurchaseOrder => 'Bon de commande proposé d\'après le stock bas.',
            self::Treasury => 'Caisse, banque, charges et charges récurrentes.',
            self::Payroll => 'Salaires et paiements des employés.',
            self::Exports => 'Export comptable ZIP pour le comptable.',
            self::PublicMenu => 'Page publique de la carte et son QR code.',
            self::ExpressOrder => 'Un QR code par table : le client commande depuis sa table, l\'équipe valide, le stock baisse.',
        };
    }

    /** Fonctionnalité dont dépend une adresse de l'API, ou null si elle fait partie du cœur. */
    public static function forPath(string $path): ?self
    {
        return match (true) {
            1 === preg_match('#^/api/closures/count(-sheet)?$#', $path) => self::SalesCount,
            1 === preg_match('#^/api/(planning|shifts|my-planning)(/|$)#', $path) => self::Planning,
            '/api/handover' === $path => self::Handover,
            '/api/purchase-order' === $path => self::PurchaseOrder,
            1 === preg_match('#^/api/(treasury|expenses|recurring-expenses|expense-categories)(/|$)#', $path) => self::Treasury,
            1 === preg_match('#^/api/(payroll|salary-payments)(/|$)|^/api/employees/\d+/payroll$#', $path) => self::Payroll,
            str_starts_with($path, '/api/exports/') => self::Exports,
            1 === preg_match('#^/api/(orders|tables)(/|$)#', $path) => self::ExpressOrder,
            '/api/menu/qr' === $path || str_starts_with($path, '/menu/') => self::PublicMenu,
            default => null,
        };
    }
}
