<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/**
 * Formules : la dernière s'appelle Premium, chaque formule a sa phrase « pour qui ».
 * Fonctions de chaque formule (inchangées, rappel) :
 * - Essentiel : carte en ligne, bon de commande, export comptable ;
 * - Pro : tout l'Essentiel, plus lecture des photos, comptage des ventes, passation, trésorerie, commande express ;
 * - Premium : tout le Pro, plus planning et présence, paie.
 */
final class Version20261223090000 extends AbstractMigration
{
    private const FEATURES = [
        'essentiel' => ['public_menu', 'purchase_order', 'exports'],
        'pro' => ['public_menu', 'purchase_order', 'exports', 'photo_reading', 'sales_count', 'handover', 'treasury', 'express_order'],
        'complet' => ['public_menu', 'purchase_order', 'exports', 'photo_reading', 'sales_count', 'handover', 'treasury', 'express_order', 'planning', 'payroll'],
    ];

    public function getDescription(): string
    {
        return 'Formules : nom Premium et phrases « pour qui »';
    }

    public function up(Schema $schema): void
    {
        $taglines = [
            'essentiel' => 'Pour le gérant qui veut maîtriser son stock et ses achats.',
            'pro' => 'Pour le café avec une équipe en service.',
            'complet' => "Pour gérer toute l'équipe, jusqu'à la paie.",
        ];
        foreach ($taglines as $code => $tagline) {
            $this->addSql('UPDATE plan SET tagline = ?, features = ? WHERE code = ?', [$tagline, json_encode(self::FEATURES[$code]), $code]);
        }
        $this->addSql("UPDATE plan SET name = 'Premium' WHERE code = 'complet'");
    }

    public function down(Schema $schema): void
    {
        $this->addSql("UPDATE plan SET name = 'Complet' WHERE code = 'complet'");
        $this->addSql('UPDATE plan SET tagline = ? WHERE code = ?', ['Stock, factures, clôtures, bon de commande, carte en ligne et export comptable.', 'essentiel']);
        $this->addSql('UPDATE plan SET tagline = ? WHERE code = ?', ["Tout l'Essentiel, plus la lecture des photos, le comptage des ventes, la passation et la trésorerie.", 'pro']);
        $this->addSql('UPDATE plan SET tagline = ? WHERE code = ?', ["Tout le Pro, plus le planning, la présence et la paie de l'équipe.", 'complet']);
    }
}
