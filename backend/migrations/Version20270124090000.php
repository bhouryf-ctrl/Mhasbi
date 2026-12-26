<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/** Taux de paie saisis par le propriétaire (CNSS, TFP, FOPROLOS, CSS, IRPP, SMIG), chacun à partir de son mois. */
final class Version20270124090000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Taux de paie saisis par l\'établissement, avec leur date de début';
    }

    public function up(Schema $schema): void
    {
        $this->addSql('ALTER TABLE cafe ADD payroll_rates JSON DEFAULT NULL');
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE cafe DROP payroll_rates');
    }
}
