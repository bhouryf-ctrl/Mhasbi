<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/**
 * Auto-generated Migration: Please modify to your needs!
 */
final class Version20270110090000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Caisse partagée salle et caisse, additions pas réglées, référence anti double envoi des commandes, taux de TVA des ventes';
    }

    public function up(Schema $schema): void
    {
        // this up() migration is auto-generated, please modify it to your needs
        $this->addSql('ALTER TABLE cafe ADD sales_vat_rate SMALLINT DEFAULT NULL');
        $this->addSql('ALTER TABLE cash_closure ADD shared_cash INT DEFAULT 0 NOT NULL');
        $this->addSql('ALTER TABLE cash_closure ADD open_amount INT DEFAULT 0 NOT NULL');
        $this->addSql('ALTER TABLE table_order ADD client_ref VARCHAR(40) DEFAULT NULL');
        $this->addSql('CREATE UNIQUE INDEX table_order_client_ref ON table_order (cafe_id, client_ref)');
    }

    public function down(Schema $schema): void
    {
        // this down() migration is auto-generated, please modify it to your needs
        $this->addSql('ALTER TABLE cafe DROP sales_vat_rate');
        $this->addSql('ALTER TABLE cash_closure DROP shared_cash');
        $this->addSql('ALTER TABLE cash_closure DROP open_amount');
        $this->addSql('DROP INDEX table_order_client_ref');
        $this->addSql('ALTER TABLE table_order DROP client_ref');
    }
}
