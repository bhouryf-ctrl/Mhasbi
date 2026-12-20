<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/**
 * Commandes à table : une seule vente du jour partagée par les commandes (plus une clôture par ticket),
 * moyen de paiement (espèces ou carte) et changements montrés au client.
 */
final class Version20261221090000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Commandes à table : clôture du jour partagée, paiement, changements';
    }

    public function up(Schema $schema): void
    {
        $this->addSql('DROP INDEX IF EXISTS UNIQ_F9D55EE0FA43E9DA');
        $this->addSql('CREATE INDEX IDX_F9D55EE0FA43E9DA ON table_order (closure_id)');
        $this->addSql('ALTER TABLE table_order ADD payment_method VARCHAR(4) DEFAULT NULL');
        $this->addSql("ALTER TABLE table_order ADD adjustments JSON DEFAULT '[]' NOT NULL");
        $this->addSql('ALTER TABLE table_order ALTER adjustments DROP DEFAULT');
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE table_order DROP payment_method');
        $this->addSql('ALTER TABLE table_order DROP adjustments');
        $this->addSql('DROP INDEX IDX_F9D55EE0FA43E9DA');
        $this->addSql('CREATE UNIQUE INDEX UNIQ_F9D55EE0FA43E9DA ON table_order (closure_id)');
    }
}
