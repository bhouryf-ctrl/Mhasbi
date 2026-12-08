<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/**
 * Auto-generated Migration: Please modify to your needs!
 */
final class Version20261208213545 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Postes du planning, feuille de présence, produits suivis à chaque service';
    }

    public function up(Schema $schema): void
    {
        // this up() migration is auto-generated, please modify it to your needs
        $this->addSql('ALTER TABLE employee ADD posts JSON DEFAULT \'[]\' NOT NULL');
        $this->addSql('ALTER TABLE product ADD shift_check BOOLEAN DEFAULT false NOT NULL');
        $this->addSql('ALTER TABLE shift ADD post VARCHAR(40) DEFAULT NULL');
        $this->addSql('ALTER TABLE shift ADD attendance VARCHAR(10) DEFAULT NULL');
        $this->addSql('ALTER TABLE shift ADD attendance_note VARCHAR(120) DEFAULT NULL');
    }

    public function down(Schema $schema): void
    {
        // this down() migration is auto-generated, please modify it to your needs
        $this->addSql('ALTER TABLE employee DROP posts');
        $this->addSql('ALTER TABLE product DROP shift_check');
        $this->addSql('ALTER TABLE shift DROP post');
        $this->addSql('ALTER TABLE shift DROP attendance');
        $this->addSql('ALTER TABLE shift DROP attendance_note');
    }
}
