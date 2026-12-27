<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/** Tables affectées à un serveur ; chaque vente de table garde le serveur du moment, pour le chiffre d'affaires par serveur. */
final class Version20270127090000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Serveur affecté à une table et serveur de chaque vente de table';
    }

    public function up(Schema $schema): void
    {
        $this->addSql('ALTER TABLE dining_table ADD server_id INT DEFAULT NULL');
        $this->addSql('ALTER TABLE dining_table ADD CONSTRAINT FK_25538021844E6B7 FOREIGN KEY (server_id) REFERENCES employee (id) ON DELETE SET NULL NOT DEFERRABLE');
        $this->addSql('CREATE INDEX IDX_25538021844E6B7 ON dining_table (server_id)');
        $this->addSql('ALTER TABLE table_order ADD server_id INT DEFAULT NULL');
        $this->addSql('ALTER TABLE table_order ADD server_name VARCHAR(80) DEFAULT NULL');
        $this->addSql('ALTER TABLE table_order ADD CONSTRAINT FK_F9D55EE01844E6B7 FOREIGN KEY (server_id) REFERENCES employee (id) ON DELETE SET NULL NOT DEFERRABLE');
        $this->addSql('CREATE INDEX IDX_F9D55EE01844E6B7 ON table_order (server_id)');
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE table_order DROP server_id');
        $this->addSql('ALTER TABLE table_order DROP server_name');
        $this->addSql('ALTER TABLE dining_table DROP server_id');
    }
}
