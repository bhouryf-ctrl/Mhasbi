<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/**
 * Commande de salle : options des articles (cuisson, sucre, suppléments), poste qui prépare (cuisine ou bar),
 * options et remarque de chaque plat commandé, plat prêt. Ajouts seulement : rien n'est perdu.
 */
final class Version20270114090000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Options par plat, envoi en cuisine et au bar';
    }

    public function up(Schema $schema): void
    {
        $this->addSql('ALTER TABLE article ADD options JSON DEFAULT \'[]\' NOT NULL');
        $this->addSql('ALTER TABLE article ADD station VARCHAR(8) DEFAULT NULL');
        $this->addSql('ALTER TABLE order_line ADD options JSON DEFAULT \'[]\' NOT NULL');
        $this->addSql('ALTER TABLE order_line ADD note VARCHAR(120) DEFAULT NULL');
        $this->addSql('ALTER TABLE order_line ADD station VARCHAR(8) DEFAULT NULL');
        $this->addSql('ALTER TABLE order_line ADD ready_at TIMESTAMP(0) WITHOUT TIME ZONE DEFAULT NULL');
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE article DROP options');
        $this->addSql('ALTER TABLE article DROP station');
        $this->addSql('ALTER TABLE order_line DROP options');
        $this->addSql('ALTER TABLE order_line DROP note');
        $this->addSql('ALTER TABLE order_line DROP station');
        $this->addSql('ALTER TABLE order_line DROP ready_at');
    }
}
