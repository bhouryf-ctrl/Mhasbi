<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

final class Version20261231200000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Pourboires notés à la clôture de caisse : choix du propriétaire (serveur ou équipe, espèces ou paie)';
    }

    public function up(Schema $schema): void
    {
        $this->addSql("ALTER TABLE cafe ADD tips_to VARCHAR(10) DEFAULT 'team' NOT NULL");
        $this->addSql("ALTER TABLE cafe ADD tips_payout VARCHAR(10) DEFAULT 'cash' NOT NULL");
        $this->addSql("ALTER TABLE tip_pool ADD payout VARCHAR(10) DEFAULT 'cash' NOT NULL");
        $this->addSql('ALTER TABLE tip_pool ADD closure_id INT DEFAULT NULL');
        $this->addSql('ALTER TABLE tip_pool ADD CONSTRAINT FK_6CA26A74FA43E9DA FOREIGN KEY (closure_id) REFERENCES cash_closure (id) ON DELETE CASCADE NOT DEFERRABLE');
        $this->addSql('CREATE INDEX IDX_6CA26A74FA43E9DA ON tip_pool (closure_id)');
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE tip_pool DROP CONSTRAINT FK_6CA26A74FA43E9DA');
        $this->addSql('DROP INDEX IDX_6CA26A74FA43E9DA');
        $this->addSql('ALTER TABLE tip_pool DROP closure_id');
        $this->addSql('ALTER TABLE tip_pool DROP payout');
        $this->addSql('ALTER TABLE cafe DROP tips_payout');
        $this->addSql('ALTER TABLE cafe DROP tips_to');
    }
}
