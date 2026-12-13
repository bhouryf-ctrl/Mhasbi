<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/**
 * Auto-generated Migration: Please modify to your needs!
 */
final class Version20261213100824 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Formule prévue après la formule en cours ; une seule demande d\'abonnement en attente par établissement';
    }

    public function up(Schema $schema): void
    {
        // Essentiel comprend l'export comptable : la description le dit (sauf si l'éditeur l'a déjà réécrite)
        $this->addSql("UPDATE plan SET tagline = ? WHERE code = 'essentiel' AND tagline = ?", ['Stock, factures, clôtures, bon de commande, carte en ligne et export comptable.', 'Stock, factures, clôtures, bon de commande et carte en ligne.']);
        $this->addSql('ALTER TABLE cafe ADD next_plan_starts_on DATE DEFAULT NULL');
        $this->addSql('ALTER TABLE cafe ADD next_plan_ends_on DATE DEFAULT NULL');
        $this->addSql('ALTER TABLE cafe ADD next_plan_id INT DEFAULT NULL');
        $this->addSql('ALTER TABLE cafe ADD CONSTRAINT FK_4FBD7F102A172839 FOREIGN KEY (next_plan_id) REFERENCES plan (id) ON DELETE SET NULL NOT DEFERRABLE');
        $this->addSql('CREATE INDEX IDX_4FBD7F102A172839 ON cafe (next_plan_id)');
        // Doublons déjà présents : on garde la plus ancienne demande en attente
        $this->addSql("UPDATE subscription_request SET status = 'cancelled', decided_at = NOW() WHERE status = 'pending' AND id NOT IN (SELECT MIN(id) FROM subscription_request WHERE status = 'pending' GROUP BY cafe_id)");
        $this->addSql('CREATE UNIQUE INDEX subscription_request_one_pending ON subscription_request (cafe_id) WHERE status = \'pending\'');
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE cafe DROP CONSTRAINT FK_4FBD7F102A172839');
        $this->addSql('DROP INDEX IDX_4FBD7F102A172839');
        $this->addSql('ALTER TABLE cafe DROP next_plan_starts_on');
        $this->addSql('ALTER TABLE cafe DROP next_plan_ends_on');
        $this->addSql('ALTER TABLE cafe DROP next_plan_id');
        $this->addSql('DROP INDEX subscription_request_one_pending');
    }
}
