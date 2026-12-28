<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/** Menus à prix fixe : articles choisis dans une ligne de commande, et postes qui ont fini. */
final class Version20270201100000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Menus à prix fixe';
    }

    public function up(Schema $schema): void
    {
        $this->addSql("ALTER TABLE order_line ADD parts JSON DEFAULT '[]' NOT NULL");
        $this->addSql("ALTER TABLE order_line ADD ready_stations JSON DEFAULT '[]' NOT NULL");
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE order_line DROP parts');
        $this->addSql('ALTER TABLE order_line DROP ready_stations');
    }
}
