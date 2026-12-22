<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/** Notifications push pour le client d'une réservation (sans compte). */
final class Version20261231160000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Notifications push : abonnement lié à une réservation';
    }

    public function up(Schema $schema): void
    {
        $this->addSql('DROP INDEX uniq_562830f3c4420f7b');
        $this->addSql('ALTER TABLE push_subscription ADD reservation_id INT DEFAULT NULL');
        $this->addSql('ALTER TABLE push_subscription ALTER user_id DROP NOT NULL');
        $this->addSql('ALTER TABLE push_subscription ADD CONSTRAINT FK_562830F3B83297E7 FOREIGN KEY (reservation_id) REFERENCES reservation (id) ON DELETE CASCADE NOT DEFERRABLE');
        $this->addSql('CREATE INDEX IDX_562830F3C4420F7B ON push_subscription (endpoint)');
        $this->addSql('CREATE INDEX IDX_562830F3B83297E7 ON push_subscription (reservation_id)');
    }

    public function down(Schema $schema): void
    {
        // Les abonnements des clients (réservations) n'existaient pas avant : seuls eux sont retirés
        $this->addSql('DELETE FROM push_subscription WHERE reservation_id IS NOT NULL OR user_id IS NULL');
        $this->addSql('DROP INDEX IDX_562830F3B83297E7');
        $this->addSql('DROP INDEX IDX_562830F3C4420F7B');
        $this->addSql('ALTER TABLE push_subscription DROP CONSTRAINT FK_562830F3B83297E7');
        $this->addSql('ALTER TABLE push_subscription DROP reservation_id');
        $this->addSql('ALTER TABLE push_subscription ALTER user_id SET NOT NULL');
        $this->addSql('CREATE UNIQUE INDEX UNIQ_562830F3C4420F7B ON push_subscription (endpoint)');
    }
}
