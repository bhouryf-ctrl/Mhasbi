<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/** Chaque vente validée garde son taux de TVA. Les ventes déjà enregistrées reçoivent le taux actuel de leur article. */
final class Version20270119090000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Taux de TVA gardé sur chaque vente';
    }

    public function up(Schema $schema): void
    {
        $this->addSql('ALTER TABLE sale_line ADD vat_rate INT DEFAULT NULL');
        $this->addSql("UPDATE sale_line SET vat_rate = a.vat_rate FROM article a, cash_closure c WHERE a.id = sale_line.article_id AND c.id = sale_line.closure_id AND c.status = 'validated'");
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE sale_line DROP vat_rate');
    }
}
