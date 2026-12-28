<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/** Commandes à emporter et à livrer : sans table, avec le client, l'heure demandée et le livreur. */
final class Version20270203080000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'À emporter et livraison';
    }

    public function up(Schema $schema): void
    {
        $this->addSql('ALTER TABLE table_order ALTER dining_table_id DROP NOT NULL');
        $this->addSql('ALTER TABLE table_order ADD away VARCHAR(10) DEFAULT NULL, ADD customer_name VARCHAR(80) DEFAULT NULL, ADD customer_phone VARCHAR(20) DEFAULT NULL, ADD address VARCHAR(200) DEFAULT NULL, ADD wanted_at TIMESTAMP(0) WITHOUT TIME ZONE DEFAULT NULL, ADD departed_at TIMESTAMP(0) WITHOUT TIME ZONE DEFAULT NULL, ADD courier VARCHAR(60) DEFAULT NULL');
    }

    public function down(Schema $schema): void
    {
        $this->addSql('DELETE FROM table_order WHERE dining_table_id IS NULL');
        $this->addSql('ALTER TABLE table_order DROP away, DROP customer_name, DROP customer_phone, DROP address, DROP wanted_at, DROP departed_at, DROP courier');
        $this->addSql('ALTER TABLE table_order ALTER dining_table_id SET NOT NULL');
    }
}
