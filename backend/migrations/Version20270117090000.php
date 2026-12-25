<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/** Lecture automatique qui a échoué : le motif est gardé pour le dire au gérant et proposer de relire la photo. */
final class Version20270117090000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Motif d\'échec de la lecture des factures et tickets';
    }

    public function up(Schema $schema): void
    {
        $this->addSql('ALTER TABLE invoice ADD reading_error VARCHAR(20) DEFAULT NULL');
        $this->addSql('ALTER TABLE cash_closure ADD reading_error VARCHAR(20) DEFAULT NULL');
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE invoice DROP reading_error');
        $this->addSql('ALTER TABLE cash_closure DROP reading_error');
    }
}
