<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

final class Version20270105090000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Restaurants : commande prise par le serveur, addition par table et partagée';
    }

    public function up(Schema $schema): void
    {
        $this->addSql('ALTER TABLE table_order ADD paid_at TIMESTAMP(0) WITHOUT TIME ZONE DEFAULT NULL');
        $this->addSql('ALTER TABLE table_order ADD payments JSON DEFAULT NULL');
        $this->addSql('ALTER TABLE table_order ADD taken_by_id INT DEFAULT NULL');
        $this->addSql('ALTER TABLE table_order ADD CONSTRAINT FK_F9D55EE017F014F6 FOREIGN KEY (taken_by_id) REFERENCES "user" (id) ON DELETE SET NULL NOT DEFERRABLE');
        $this->addSql('CREATE INDEX IDX_F9D55EE017F014F6 ON table_order (taken_by_id)');
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE table_order DROP CONSTRAINT FK_F9D55EE017F014F6');
        $this->addSql('DROP INDEX IDX_F9D55EE017F014F6');
        $this->addSql('ALTER TABLE table_order DROP paid_at');
        $this->addSql('ALTER TABLE table_order DROP payments');
        $this->addSql('ALTER TABLE table_order DROP taken_by_id');
    }
}
