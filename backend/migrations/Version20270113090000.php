<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/**
 * Étape 4 : historique des changements de paiement (texte), preuve de TVA des dépenses (fournisseur,
 * matricule fiscal, photo de la facture ; les dépenses déjà saisies gardent leur TVA), familles des
 * catégories choisies par le propriétaire, tables réunies pour une réservation.
 * Ajouts seulement, sans perte : le retour en arrière ne garde que les 160 premiers caractères de l'historique.
 */
final class Version20270113090000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Historique des paiements, preuve de TVA des dépenses, familles des catégories, tables réunies';
    }

    public function up(Schema $schema): void
    {
        $this->addSql('ALTER TABLE cafe ADD category_families JSON DEFAULT \'{}\' NOT NULL');
        $this->addSql('ALTER TABLE expense ADD supplier_name VARCHAR(120) DEFAULT NULL');
        $this->addSql('ALTER TABLE expense ADD supplier_tax_id VARCHAR(30) DEFAULT NULL');
        $this->addSql('ALTER TABLE expense ADD receipt VARCHAR(255) DEFAULT NULL');
        $this->addSql('ALTER TABLE expense ADD vat_grandfathered BOOLEAN DEFAULT true NOT NULL');
        $this->addSql('ALTER TABLE register_ticket ALTER payment_change TYPE TEXT');
        $this->addSql('ALTER TABLE table_order ALTER payment_change TYPE TEXT');
        $this->addSql('ALTER TABLE reservation ADD extra_tables JSON DEFAULT \'[]\' NOT NULL');
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE cafe DROP category_families');
        $this->addSql('ALTER TABLE expense DROP supplier_name');
        $this->addSql('ALTER TABLE expense DROP supplier_tax_id');
        $this->addSql('ALTER TABLE expense DROP receipt');
        $this->addSql('ALTER TABLE expense DROP vat_grandfathered');
        $this->addSql('ALTER TABLE register_ticket ALTER payment_change TYPE VARCHAR(160) USING LEFT(payment_change, 160)');
        $this->addSql('ALTER TABLE table_order ALTER payment_change TYPE VARCHAR(160) USING LEFT(payment_change, 160)');
        $this->addSql('ALTER TABLE reservation DROP extra_tables');
    }
}
