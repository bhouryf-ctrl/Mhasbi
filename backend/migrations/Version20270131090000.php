<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/** Nombre de clients d'une tablée, et plats réglés à part. */
final class Version20270131090000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Clients par table et addition partagée par plats';
    }

    public function up(Schema $schema): void
    {
        $this->addSql('ALTER TABLE table_order ADD sitting VARCHAR(16) DEFAULT NULL');
        $this->addSql('ALTER TABLE table_order ADD guests SMALLINT DEFAULT NULL');
        $this->addSql('ALTER TABLE table_order ADD split_off BOOLEAN DEFAULT false NOT NULL');
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE table_order DROP sitting');
        $this->addSql('ALTER TABLE table_order DROP guests');
        $this->addSql('ALTER TABLE table_order DROP split_off');
    }
}
