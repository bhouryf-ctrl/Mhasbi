<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/**
 * Commande express : emplacement GPS de l'établissement, pour n'accepter les commandes que sur place.
 */
final class Version20261220090000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Emplacement GPS de l\'établissement (commande sur place seulement)';
    }

    public function up(Schema $schema): void
    {
        $this->addSql('ALTER TABLE cafe ADD latitude DOUBLE PRECISION DEFAULT NULL');
        $this->addSql('ALTER TABLE cafe ADD longitude DOUBLE PRECISION DEFAULT NULL');
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE cafe DROP latitude');
        $this->addSql('ALTER TABLE cafe DROP longitude');
    }
}
