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
    case TicketReading = 'ticket_reading';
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
    case Loyalty = 'loyalty';
    case Planning = 'planning';
    case Payroll = 'payroll';
    case LeakTeam = 'leak_team';

    /**
     * Cette fonction existe-t-elle pour cette activité ? La seule règle : hasFeature, les cadenas, les formules
     * envoyées à l'application et le blocage des adresses passent tous par ici.
     * Hors activité, une fonction est absente (ni menu, ni cadenas, ni formule), quelle que soit la formule.
     */
    public function existsFor(BusinessType $type): bool
    {
        return match ($this) {
            self::Reservations => \in_array($type, [BusinessType::TeaRoom, BusinessType::Restaurant], true),
            self::ExpressOrder => \in_array($type, [BusinessType::Cafe, BusinessType::TeaRoom, BusinessType::Restaurant], true),
            self::Handover => \in_array($type, [BusinessType::Cafe, BusinessType::TeaRoom, BusinessType::Restaurant, BusinessType::Bakery], true),
            default => true,
        };
    }

    /** @return list<self> fonctions qui existent pour cette activité, dans l'ordre du comparatif */
    public static function forActivity(BusinessType $type): array
    {
        return array_values(array_filter(self::cases(), static fn (self $f) => $f->existsFor($type)));
    }

    /** Réponse à une adresse hors activité : sans conseiller une autre formule, aucune ne l'ouvrirait. */
    public function notForActivity(): string
    {
        return match ($this) {
            self::Reservations => 'Les réservations ne sont pas proposées pour votre activité.',
            self::ExpressOrder => 'Les tables et les commandes par QR code ne sont pas proposées pour votre activité.',
            default => sprintf('« %s » n\'est pas proposé pour votre activité.', $this->label()),
        };
    }

    /** Nom de la fonction ; avec l'activité, dans ses mots (« Prix en ligne » pour une épicerie). */
    public function label(?BusinessType $type = null): string
    {
        if (self::PublicMenu === $this && null !== $type) {
            return \App\Service\Trade\Lexicon::for($type)['onlineList'].' (QR code)';
        }

        return match ($this) {
            self::PhotoReading => 'Lecture des photos',
            self::TicketReading => 'Lecture du ticket de caisse',
            self::SalesCount => 'Comptage des ventes',
            self::Planning => 'Planning et présence',
            self::Handover => 'Restants et casse',
            self::PurchaseOrder => 'Bon de commande',
            self::Treasury => 'Trésorerie et charges',
            self::Accounting => 'Comptabilité générale',
            self::Analytics => 'Analyses des ventes',
            self::Payroll => 'Paie',
            self::Exports => 'Export comptable',
            self::PublicMenu => 'Carte en ligne (QR code)',
            self::ExpressOrder => 'Tables et commandes par QR code',
            self::Register => 'Caisse (tickets)',
            self::Reservations => 'Réservations',
            self::LeakControl => 'Contrôle anti-fuite',
            self::LeakTeam => 'Anti-fuite par équipe et alertes',
            self::EveningSummary => 'Résumé du soir sur WhatsApp',
            self::Partners => 'Partenaires et remises',
            self::Loyalty => 'Fidélité des clients',
        };
    }

    public function description(): string
    {
        return match ($this) {
            self::TicketReading => 'Le ticket final de votre caisse, pris en photo, est lu automatiquement : produits, quantités et montants.',
            self::PhotoReading => 'Les factures et les bordereaux pris en photo sont lus automatiquement.',
            self::SalesCount => 'Feuille de comptage des ventes par service, confiée au gérant ou à des employés.',
            self::Planning => 'Planning par poste, règles des services, présence et planning de chaque employé.',
            self::Handover => 'Contrôle des produits suivis à chaque changement de service.',
            self::PurchaseOrder => 'Bon de commande proposé d\'après le stock bas.',
            self::Treasury => 'Caisse, banque, charges et charges récurrentes.',
            self::Accounting => 'Journal des écritures, grand livre, balance des comptes, résultat et bilan, prêts pour le comptable.',
            self::Analytics => 'Aide à la décision, comparaisons de périodes, types et saisons, objectifs du jour, tableaux et import d\'historique.',
            self::Payroll => 'Salaires et paiements des employés.',
            self::Exports => 'Export comptable ZIP pour le comptable.',
            self::PublicMenu => 'Page publique de vos articles et de vos prix, avec son QR code.',
            self::Register => 'L\'équipe saisit chaque vente à la caisse : ticket numéroté, espèces ou carte, monnaie à rendre ; le stock baisse aussitôt.',
            self::Reservations => 'Le client réserve une table depuis la carte en ligne (date, heure, nombre de personnes) ; l\'équipe confirme et la table est bloquée sur le plan de salle.',
            self::ExpressOrder => 'Un QR code par table : le client commande depuis sa table, l\'équipe valide, le stock baisse.',
            self::LeakControl => 'Consommation attendue d\'après les ventes, comparée aux comptages : écarts par produit et par service.',
            self::LeakTeam => 'Écarts selon l\'équipe présente au service, et alerte quand un service dépasse nettement la tolérance.',
            self::Partners => 'Remises pour les membres d\'entreprises ou de clubs partenaires, vérifiées automatiquement, avec relevé mensuel.',
            self::Loyalty => 'Le client donne son numéro en payant ; au bout d\'un nombre de visites ou d\'un montant dépensé, un article lui est offert.',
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
            1 === preg_match('#^/api/loyalty(/|$)#', $path) => self::Loyalty,
            1 === preg_match('#^/api/leaks(/|$)#', $path) => self::LeakControl,
            1 === preg_match('#^/api/closures/(count(-sheet)?|machine)$#', $path) => self::SalesCount,
            1 === preg_match('#^/api/(planning|shifts|my-planning)(/|$)#', $path) => self::Planning,
            '/api/handover' === $path => self::Handover,
            1 === preg_match('#^/api/purchase-orders?(/|$)#', $path) => self::PurchaseOrder,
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
