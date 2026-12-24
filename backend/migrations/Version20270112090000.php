<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/**
 * Retenues à la source sur loyers et honoraires, forme de l'exploitant et impôt de l'an passé (acomptes).
 * Colonnes ajoutées seulement, avec valeurs par défaut : aucune donnée perdue, retour arrière possible.
 */
final class Version20270112090000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Retenues à la source (charges et catégories), forme de l\'exploitant, impôt de l\'an passé';
    }

    public function up(Schema $schema): void
    {
        $this->addSql('ALTER TABLE cafe ADD legal_form VARCHAR(12) DEFAULT NULL');
        $this->addSql('ALTER TABLE cafe ADD last_year_tax INT DEFAULT NULL');
        $this->addSql('ALTER TABLE expense ADD withholding INT DEFAULT 0 NOT NULL');
        $this->addSql('ALTER TABLE expense ADD withholding_rate DOUBLE PRECISION DEFAULT NULL');
        $this->addSql('ALTER TABLE expense_category ADD withholding_rate DOUBLE PRECISION DEFAULT NULL');
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE cafe DROP legal_form');
        $this->addSql('ALTER TABLE cafe DROP last_year_tax');
        $this->addSql('ALTER TABLE expense DROP withholding');
        $this->addSql('ALTER TABLE expense DROP withholding_rate');
        $this->addSql('ALTER TABLE expense_category DROP withholding_rate');
    }
}
