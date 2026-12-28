<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/** Prix selon l'heure. */
final class Version20270201090000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Prix selon l\'heure et le jour';
    }

    public function up(Schema $schema): void
    {
        $this->addSql("ALTER TABLE cafe ADD price_rules JSON DEFAULT '[]' NOT NULL");
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE cafe DROP price_rules');
    }
}
