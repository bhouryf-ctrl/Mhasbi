<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

final class Version20270107090000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Régime fiscal de l\'établissement (réel ou forfaitaire) pour la déclaration de TVA';
    }

    public function up(Schema $schema): void
    {
        $this->addSql('ALTER TABLE cafe ADD tax_regime VARCHAR(5) DEFAULT NULL');
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE cafe DROP tax_regime');
    }
}
