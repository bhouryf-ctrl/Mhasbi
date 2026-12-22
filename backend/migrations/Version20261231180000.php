<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/** Paie : salarié payé à la journée (ajout d'une colonne, rien n'est modifié). */
final class Version20261231180000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Paie à la journée (employee.daily_rate)';
    }

    public function up(Schema $schema): void
    {
        $this->addSql('ALTER TABLE employee ADD daily_rate INT DEFAULT NULL');
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE employee DROP daily_rate');
    }
}
