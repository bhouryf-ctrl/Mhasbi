<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/**
 * La remise partenaire est gardée sur la commande : l'addition, le ticket et le suivi du client la montrent.
 * L'acompte et le solde d'un gâteau font des tickets de caisse, avec le taux de TVA du gâteau.
 */
final class Version20270120090000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Remise partenaire sur les commandes, acomptes des gâteaux en caisse';
    }

    public function up(Schema $schema): void
    {
        $this->addSql('ALTER TABLE order_line ADD discount INT DEFAULT 0 NOT NULL');
        $this->addSql('ALTER TABLE table_order ADD partner_billed BOOLEAN DEFAULT false NOT NULL');
        $this->addSql('ALTER TABLE cake_order ADD vat_rate INT DEFAULT 0 NOT NULL');
        $this->addSql('ALTER TABLE register_ticket ADD cake_order_id INT DEFAULT NULL');
        $this->addSql('ALTER TABLE register_ticket ADD CONSTRAINT fk_register_ticket_cake FOREIGN KEY (cake_order_id) REFERENCES cake_order (id) ON DELETE SET NULL NOT DEFERRABLE INITIALLY IMMEDIATE');
        $this->addSql('CREATE INDEX idx_register_ticket_cake ON register_ticket (cake_order_id)');
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE register_ticket DROP cake_order_id');
        $this->addSql('ALTER TABLE cake_order DROP vat_rate');
        $this->addSql('ALTER TABLE order_line DROP discount');
        $this->addSql('ALTER TABLE table_order DROP partner_billed');
    }
}
