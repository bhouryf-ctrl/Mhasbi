<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/**
 * Auto-generated Migration: Please modify to your needs!
 */
final class Version20261205092440 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Activité de l\'établissement (café, restaurant, commerce…)';
    }

    public function up(Schema $schema): void
    {
        // this up() migration is auto-generated, please modify it to your needs
        // Les établissements existants étaient tous des cafés
        $this->addSql("ALTER TABLE cafe ADD business_type VARCHAR(20) DEFAULT 'cafe' NOT NULL");
        $this->addSql('ALTER TABLE cafe ALTER business_type DROP DEFAULT');
    }

    public function down(Schema $schema): void
    {
        // this down() migration is auto-generated, please modify it to your needs
        $this->addSql('ALTER TABLE cafe DROP business_type');
    }
}
