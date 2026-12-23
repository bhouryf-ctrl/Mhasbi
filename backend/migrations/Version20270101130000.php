<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

final class Version20270101130000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Planning : horaires spéciaux entre deux dates (Ramadan)';
    }

    public function up(Schema $schema): void
    {
        $this->addSql("ALTER TABLE planning_rules ADD periods JSON DEFAULT '[]' NOT NULL");
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE planning_rules DROP periods');
    }
}
