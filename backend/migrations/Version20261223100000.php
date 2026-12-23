<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

final class Version20261223100000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Pointage contrôlé : code affiché au café ou position du téléphone ; preuve notée sur chaque pointage';
    }

    public function up(Schema $schema): void
    {
        $this->addSql("ALTER TABLE cafe ADD clock_check VARCHAR(10) DEFAULT 'none' NOT NULL");
        $this->addSql('ALTER TABLE cafe ADD clock_secret VARCHAR(64) DEFAULT NULL');
        $this->addSql('ALTER TABLE shift ADD clock_in_proof VARCHAR(10) DEFAULT NULL');
        $this->addSql('ALTER TABLE shift ADD clock_out_proof VARCHAR(10) DEFAULT NULL');
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE shift DROP clock_out_proof');
        $this->addSql('ALTER TABLE shift DROP clock_in_proof');
        $this->addSql('ALTER TABLE cafe DROP clock_secret');
        $this->addSql('ALTER TABLE cafe DROP clock_check');
    }
}
