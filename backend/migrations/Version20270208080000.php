<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/** Nom court d'un article, pour les touches de la caisse et des commandes. */
final class Version20270208080000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Nom court des articles';
    }

    public function up(Schema $schema): void
    {
        $this->addSql('ALTER TABLE article ADD short_name VARCHAR(24) DEFAULT NULL');
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE article DROP short_name');
    }
}
