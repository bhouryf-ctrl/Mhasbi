<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/** Compteur de la machine à café : le réglage de l'établissement, et le relevé gardé avec les ventes du service. */
final class Version20270129090000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Compteur de la machine à café dans le comptage des ventes';
    }

    public function up(Schema $schema): void
    {
        $this->addSql('ALTER TABLE cafe ADD coffee_machine JSON DEFAULT \'[]\' NOT NULL');
        $this->addSql('ALTER TABLE cash_closure ADD coffee_machine JSON DEFAULT NULL');
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE cash_closure DROP coffee_machine');
        $this->addSql('ALTER TABLE cafe DROP coffee_machine');
    }
}
