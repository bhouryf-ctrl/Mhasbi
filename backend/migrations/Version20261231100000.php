<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/**
 * Réservations : places de chaque table, rappel envoyé au client et confirmation de sa venue.
 * Sans perte de données : trois colonnes facultatives ajoutées ; down() les retire.
 */
final class Version20261231100000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Places des tables, rappels et confirmation des réservations';
    }

    public function up(Schema $schema): void
    {
        $this->addSql('ALTER TABLE dining_table ADD seats SMALLINT DEFAULT NULL');
        $this->addSql('ALTER TABLE reservation ADD reminded_at TIMESTAMP(0) WITHOUT TIME ZONE DEFAULT NULL');
        $this->addSql('ALTER TABLE reservation ADD customer_confirmed_at TIMESTAMP(0) WITHOUT TIME ZONE DEFAULT NULL');
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE reservation DROP customer_confirmed_at');
        $this->addSql('ALTER TABLE reservation DROP reminded_at');
        $this->addSql('ALTER TABLE dining_table DROP seats');
    }
}
