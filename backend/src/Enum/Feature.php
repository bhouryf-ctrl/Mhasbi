<?php

namespace App\Enum;

/**
 * Fonctionnalités qu'ouvre ou ferme l'éditeur de Mhasbi, établissement par établissement (back-office).
 * Le cœur (journée, documents, stock, carte, fournisseurs, tableau de bord) reste toujours ouvert.
 */
enum Feature: string
{
    // Ordre du tableau comparatif des formules (page « Abonnement » et back-office)
    case PublicMenu = 'public_menu';
    case PurchaseOrder = 'purchase_order';
    case Exports = 'exports';
    case PhotoReading = 'photo_reading';
    case SalesCount = 'sales_count';
    case Handover = 'handover';
    case Treasury = 'treasury';
    case Accounting = 'accounting';
    case Analytics = 'analytics';
    case ExpressOrder = 'express_order';
    case Register = 'register';
    case Reservations = 'reservations';
    case LeakControl = 'leak_control';
    case EveningSummary = 'evening_summary';
    case Partners = 'partners';
    case Planning = 'planning';
    case Payroll = 'payroll';
    case LeakTeam = 'leak_team';

    public function label(): string
    {
        return match ($this) {
            self::PhotoReading => 'Lecture des photos',
            self::SalesCount => 'Comptage des ventes',
            self::Planning => 'Planning et présence',
            self::Handover => 'Passation de service',
            self::PurchaseOrder => 'Bon de commande',
            self::Treasury => 'Trésorerie et charges',
            self::Accounting => 'Comptabilité générale',
            self::Analytics => 'Analyses des ventes',
            self::Payroll => 'Paie',
            self::Exports => 'Export comptable',
            self::PublicMenu => 'Carte en ligne (QR code)',
            self::ExpressOrder => 'Commande express à table',
            self::Register => 'Caisse (tickets)',
            self::Reservations => 'Réservations',
            self::LeakControl => 'Contrôle anti-fuite',
            self::LeakTeam => 'Anti-fuite par équipe et alertes',
            self::EveningSummary => 'Résumé du soir sur WhatsApp',
            self::Partners => 'Partenaires et remises',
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
            self::Accounting => 'Journal des écritures, grand livre, balance des comptes, résultat et bilan, prêts pour le comptable.',
            self::Analytics => 'Aide à la décision, comparaisons de périodes, types et saisons, objectifs du jour, tableaux et import d\'historique.',
            self::Payroll => 'Salaires et paiements des employés.',
            self::Exports => 'Export comptable ZIP pour le comptable.',
            self::PublicMenu => 'Page publique de la carte et son QR code.',
            self::Register => 'Le serveur saisit chaque vente à la caisse : ticket numéroté, espèces ou carte, monnaie à rendre ; le stock baisse aussitôt.',
            self::Reservations => 'Le client réserve une table depuis la carte en ligne (date, heure, nombre de personnes) ; l\'équipe confirme et la table est bloquée sur le plan de salle.',
            self::ExpressOrder => 'Un QR code par table : le client commande depuis sa table, l\'équipe valide, le stock baisse.',
            self::LeakControl => 'Consommation attendue d\'après les ventes et les recettes, comparée aux comptages : écarts par produit et par service.',
            self::LeakTeam => 'Écarts selon l\'équipe présente au service, et alerte quand un service dépasse nettement la tolérance.',
            self::Partners => 'Remises pour les membres d\'entreprises ou de clubs partenaires, vérifiées automatiquement, avec relevé mensuel.',
            self::EveningSummary => 'Chaque soir, le résumé de la journée (ventes, sorties d\'argent, caisse, fuite) envoyé sur WhatsApp au propriétaire.',
        };
    }

    /** Mode de vente dont dépend la fonctionnalité (un seul mode à la fois), ou null */
    public function salesMode(): ?string
    {
        return match ($this) {
            self::SalesCount => 'count',
            self::ExpressOrder => 'tables',
            self::Register => 'register',
            default => null,
        };
    }

    /** Fonctionnalité dont dépend une adresse de l'API, ou null si elle fait partie du cœur. */
    public static function forPath(string $path): ?self
    {
        return match (true) {
            1 === preg_match('#^/api/leaks/team(/|$)#', $path) => self::LeakTeam,
            1 === preg_match('#^/api/evening-summary/(settings|preview)$#', $path) => self::EveningSummary,
            1 === preg_match('#^/api/partners(/|$)#', $path) => self::Partners,
            1 === preg_match('#^/api/leaks(/|$)#', $path) => self::LeakControl,
            1 === preg_match('#^/api/closures/count(-sheet)?$#', $path) => self::SalesCount,
            1 === preg_match('#^/api/(planning|shifts|my-planning)(/|$)#', $path) => self::Planning,
            '/api/handover' === $path => self::Handover,
            '/api/purchase-order' === $path => self::PurchaseOrder,
            // L'import du stock et des recettes sert à la mise en route : ouvert à toutes les formules
            1 === preg_match('#^/api/analytics/(?!stock-import$)#', $path) => self::Analytics,
            1 === preg_match('#^/api/(accounting/|exports/ledger$)#', $path) => self::Accounting,
            1 === preg_match('#^/api/(treasury|expenses|recurring-expenses|expense-categories)(/|$)#', $path) => self::Treasury,
            1 === preg_match('#^/api/(payroll|salary-payments)(/|$)|^/api/employees/\d+/payroll$#', $path) => self::Payroll,
            str_starts_with($path, '/api/exports/') => self::Exports,
            1 === preg_match('#^/api/(orders|tables)(/|$)#', $path) => self::ExpressOrder,
            1 === preg_match('#^/api/till(/|$)#', $path) => self::Register,
            1 === preg_match('#^/api/reservations(/|$)#', $path) => self::Reservations,
            '/api/menu/qr' === $path || str_starts_with($path, '/menu/') => self::PublicMenu,
            default => null,
        };
    }
}
