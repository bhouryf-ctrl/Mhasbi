<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/** Lecture du ticket de caisse, séparée de celle des factures : comprise dans l'Essentiel d'un café, 35 tickets par mois. */
final class Version20270127100000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Lecture du ticket de caisse : Essentiel des cafés (35 par mois), Pro et Premium';
    }

    public function up(Schema $schema): void
    {
        $this->addSql('ALTER TABLE plan ADD tickets_per_month INT DEFAULT NULL');
        $this->addSql('ALTER TABLE photo_usage ADD tickets INT DEFAULT 0 NOT NULL');
        // Les formules qui lisaient les photos lisaient déjà les tickets : rien ne se ferme
        $this->addSql("UPDATE plan SET features = (features::jsonb || '[\"ticket_reading\"]')::json WHERE features::jsonb @> '[\"photo_reading\"]'");
        $this->addSql("UPDATE plan SET tickets_per_month = 35, extra_features = jsonb_set(extra_features::jsonb, '{cafe}', COALESCE(extra_features::jsonb->'cafe', '[]') || '[\"ticket_reading\"]')::json WHERE code = 'essentiel'");
        // Lecture fermée par l'éditeur pour un établissement : elle le reste pour les tickets
        $this->addSql("UPDATE cafe SET disabled_features = (disabled_features::jsonb || '[\"ticket_reading\"]')::json WHERE disabled_features::jsonb @> '[\"photo_reading\"]'");
    }

    public function down(Schema $schema): void
    {
        $this->addSql("UPDATE cafe SET disabled_features = (disabled_features::jsonb - 'ticket_reading')::json");
        $this->addSql("UPDATE plan SET features = (features::jsonb - 'ticket_reading')::json");
        $this->addSql("UPDATE plan SET extra_features = jsonb_set(extra_features::jsonb, '{cafe}', (extra_features::jsonb->'cafe') - 'ticket_reading')::json WHERE extra_features::jsonb->'cafe' IS NOT NULL");
        $this->addSql('ALTER TABLE photo_usage DROP tickets');
        $this->addSql('ALTER TABLE plan DROP tickets_per_month');
    }
}
