<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/**
 * Demandes de l'équipe : avis du gérant avant la décision du propriétaire (colonnes ajoutées, vides par défaut).
 */
final class Version20261230090000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Avis du gérant sur les demandes de l\'équipe';
    }

    public function up(Schema $schema): void
    {
        $this->addSql('ALTER TABLE staff_request ADD review VARCHAR(10) DEFAULT NULL');
        $this->addSql('ALTER TABLE staff_request ADD reviewed_at TIMESTAMP(0) WITHOUT TIME ZONE DEFAULT NULL');
        $this->addSql('ALTER TABLE staff_request ADD review_note VARCHAR(300) DEFAULT NULL');
        $this->addSql('ALTER TABLE staff_request ADD reviewed_by_id INT DEFAULT NULL');
        $this->addSql('ALTER TABLE staff_request ADD CONSTRAINT FK_67219829FC6B21F1 FOREIGN KEY (reviewed_by_id) REFERENCES "user" (id) ON DELETE SET NULL NOT DEFERRABLE');
        $this->addSql('CREATE INDEX IDX_67219829FC6B21F1 ON staff_request (reviewed_by_id)');
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE staff_request DROP CONSTRAINT FK_67219829FC6B21F1');
        $this->addSql('DROP INDEX IDX_67219829FC6B21F1');
        $this->addSql('ALTER TABLE staff_request DROP review');
        $this->addSql('ALTER TABLE staff_request DROP reviewed_at');
        $this->addSql('ALTER TABLE staff_request DROP review_note');
        $this->addSql('ALTER TABLE staff_request DROP reviewed_by_id');
    }
}
