<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

final class Version20261231190000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Paie chaque semaine : rythme de versement du salarié et semaine payée';
    }

    public function up(Schema $schema): void
    {
        $this->addSql("ALTER TABLE employee ADD pay_frequency VARCHAR(5) DEFAULT 'month' NOT NULL");
        $this->addSql('ALTER TABLE salary_payment ADD week_start DATE DEFAULT NULL');
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE salary_payment DROP week_start');
        $this->addSql('ALTER TABLE employee DROP pay_frequency');
    }
}
