<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/** Plusieurs plans par établissement (intérieur, extérieur, étage…). Les tables et repères déjà posés restent sur le premier. */
final class Version20270128090000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Plusieurs plans de salle : intérieur, extérieur, étage';
    }

    public function up(Schema $schema): void
    {
        $this->addSql('ALTER TABLE dining_table ADD plan SMALLINT DEFAULT 1 NOT NULL');
        $this->addSql('ALTER TABLE cafe ADD floor_plans JSON DEFAULT \'[]\' NOT NULL');
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE cafe DROP floor_plans');
        $this->addSql('ALTER TABLE dining_table DROP plan');
    }
}
