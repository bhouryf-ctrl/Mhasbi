<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/**
 * Un seul tiroir pour les services du jour : une vente « Matin » comptée avec le tiroir du soir y reste rattachée,
 * pour que ses espèces y soient attendues sans être ajoutées une deuxième fois en trésorerie.
 */
final class Version20270121090000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Services du jour comptés dans le même tiroir';
    }

    public function up(Schema $schema): void
    {
        $this->addSql('ALTER TABLE cash_closure ADD counted_with_id INT DEFAULT NULL');
        $this->addSql('ALTER TABLE cash_closure ADD CONSTRAINT fk_cash_closure_counted_with FOREIGN KEY (counted_with_id) REFERENCES cash_closure (id) ON DELETE SET NULL NOT DEFERRABLE INITIALLY IMMEDIATE');
        $this->addSql('CREATE INDEX IDX_16EB9F8DA1298D52 ON cash_closure (counted_with_id)');
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE cash_closure DROP counted_with_id');
    }
}
