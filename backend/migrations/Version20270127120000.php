<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/**
 * Stock de départ : le premier comptage d'un produit était noté comme un gain d'inventaire et augmentait le gain du mois.
 * Il a maintenant son propre type de mouvement ; les quantités et les valeurs du stock ne changent pas.
 * Ticket recopié à la main : il reste un ticket même détaillé ligne par ligne.
 * Salarié : jour d'ajout de sa fiche. Commande à table : poids d'un article vendu au kilo.
 */
final class Version20270127120000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Stock de départ séparé des écarts d\'inventaire ; ticket de caisse recopié à la main ; ajout d\'un salarié ; poids commandé à table';
    }

    public function up(Schema $schema): void
    {
        $this->addSql("UPDATE stock_movement m SET type = 'opening'
             WHERE m.type = 'inventory' AND m.quantity > 0 AND m.cancelled = false
               AND NOT EXISTS (SELECT 1 FROM stock_movement b WHERE b.product_id = m.product_id AND b.id < m.id AND b.cancelled = false)");
        $this->addSql('ALTER TABLE cash_closure ADD copied_ticket BOOLEAN DEFAULT false NOT NULL');
        $this->addSql('UPDATE cash_closure SET copied_ticket = true WHERE ticket_check IS NOT NULL');
        $this->addSql('ALTER TABLE employee ADD added_on DATE DEFAULT NULL');
        $this->addSql('ALTER TABLE order_line ADD grams INT DEFAULT NULL');
    }

    public function down(Schema $schema): void
    {
        $this->addSql("UPDATE stock_movement SET type = 'inventory' WHERE type = 'opening'");
        $this->addSql('ALTER TABLE cash_closure DROP copied_ticket');
        $this->addSql('ALTER TABLE employee DROP added_on');
        $this->addSql('ALTER TABLE order_line DROP grams');
    }
}
