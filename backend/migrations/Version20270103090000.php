<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/** Trace du changement de moyen de paiement sur les tickets de caisse et les commandes des tables. */
final class Version20270103090000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Trace du changement de paiement (ticket de caisse, commande de table)';
    }

    public function up(Schema $schema): void
    {
        $this->addSql('ALTER TABLE register_ticket ADD payment_change VARCHAR(160) DEFAULT NULL');
        $this->addSql('ALTER TABLE table_order ADD payment_change VARCHAR(160) DEFAULT NULL');
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE register_ticket DROP payment_change');
        $this->addSql('ALTER TABLE table_order DROP payment_change');
    }
}
