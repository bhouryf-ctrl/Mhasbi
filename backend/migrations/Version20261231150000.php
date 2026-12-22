<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/** Réservations : nombre de personnes entrées avec le QR code (un scan par personne). */
final class Version20261231150000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Réservations : colonne arrived_guests';
    }

    public function up(Schema $schema): void
    {
        $this->addSql('ALTER TABLE reservation ADD arrived_guests INT DEFAULT 0 NOT NULL');
        // Les groupes déjà notés arrivés sont considérés comme entrés en entier
        $this->addSql("UPDATE reservation SET arrived_guests = party_size WHERE status IN ('arrived', 'left')");
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE reservation DROP arrived_guests');
    }
}
