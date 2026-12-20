<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/**
 * Choix du propriétaire : le gérant voit l'argent, les employés font la fin de service.
 */
final class Version20261222090000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Cafe : manager_sees_money, staff_handover';
    }

    public function up(Schema $schema): void
    {
        $this->addSql('ALTER TABLE cafe ADD manager_sees_money BOOLEAN DEFAULT true NOT NULL');
        $this->addSql('ALTER TABLE cafe ADD staff_handover BOOLEAN DEFAULT false NOT NULL');
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE cafe DROP manager_sees_money');
        $this->addSql('ALTER TABLE cafe DROP staff_handover');
    }
}
