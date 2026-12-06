<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

final class Version20261207090000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Nombre de couverts sur la clôture de caisse';
    }

    public function up(Schema $schema): void
    {
        $this->addSql('ALTER TABLE cash_closure ADD covers INT DEFAULT NULL');
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE cash_closure DROP covers');
    }
}
