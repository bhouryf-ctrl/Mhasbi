<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/**
 * Départ du salarié (solde de tout compte) : dernier jour travaillé, motif, préavis payé et indemnité de licenciement.
 * Sans perte de données : quatre colonnes ajoutées (vides ou à 0) ; down() les retire.
 */
final class Version20261231110000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Départ du salarié et solde de tout compte';
    }

    public function up(Schema $schema): void
    {
        $this->addSql('ALTER TABLE employee ADD left_on DATE DEFAULT NULL');
        $this->addSql('ALTER TABLE employee ADD exit_reason VARCHAR(20) DEFAULT NULL');
        $this->addSql('ALTER TABLE employee ADD exit_notice_pay INT DEFAULT 0 NOT NULL');
        $this->addSql('ALTER TABLE employee ADD exit_severance INT DEFAULT 0 NOT NULL');
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE employee DROP exit_severance');
        $this->addSql('ALTER TABLE employee DROP exit_notice_pay');
        $this->addSql('ALTER TABLE employee DROP exit_reason');
        $this->addSql('ALTER TABLE employee DROP left_on');
    }
}
