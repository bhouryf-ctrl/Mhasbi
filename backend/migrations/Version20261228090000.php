<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/**
 * Briefing du matin de Pastrami : réglage par compte (activé, heure) et dernier jour montré.
 * Trois colonnes ajoutées, avec valeurs par défaut ; down() les retire.
 */
final class Version20261228090000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Briefing du matin de Pastrami';
    }

    public function up(Schema $schema): void
    {
        $this->addSql('ALTER TABLE "user" ADD briefing_enabled BOOLEAN DEFAULT true NOT NULL');
        $this->addSql('ALTER TABLE "user" ADD briefing_from SMALLINT DEFAULT 0 NOT NULL');
        $this->addSql('ALTER TABLE "user" ADD briefing_shown_on DATE DEFAULT NULL');
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE "user" DROP briefing_enabled');
        $this->addSql('ALTER TABLE "user" DROP briefing_from');
        $this->addSql('ALTER TABLE "user" DROP briefing_shown_on');
    }
}
