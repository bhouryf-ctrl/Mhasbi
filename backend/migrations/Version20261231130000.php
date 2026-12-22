<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/** Barème de la convention collective saisi par le propriétaire (nouvelle colonne vide, rien n'est modifié dans l'existant). */
final class Version20261231130000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Barème de la convention collective : cafe.salary_grid';
    }

    public function up(Schema $schema): void
    {
        $this->addSql('ALTER TABLE cafe ADD salary_grid JSON DEFAULT NULL');
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE cafe DROP salary_grid');
    }
}
