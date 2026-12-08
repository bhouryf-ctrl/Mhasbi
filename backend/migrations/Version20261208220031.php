<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/**
 * Auto-generated Migration: Please modify to your needs!
 */
final class Version20261208220031 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Extension Comptage des ventes : activation et comptes autorisés';
    }

    public function up(Schema $schema): void
    {
        // this up() migration is auto-generated, please modify it to your needs
        $this->addSql('ALTER TABLE cafe ADD sales_count_enabled BOOLEAN DEFAULT false NOT NULL');
        $this->addSql('ALTER TABLE cafe ADD sales_count_accounts JSON DEFAULT \'[]\' NOT NULL');
    }

    public function down(Schema $schema): void
    {
        // this down() migration is auto-generated, please modify it to your needs
        $this->addSql('ALTER TABLE cafe DROP sales_count_enabled');
        $this->addSql('ALTER TABLE cafe DROP sales_count_accounts');
    }
}
