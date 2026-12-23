<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/**
 * Double authentification facultative (codes à 6 chiffres d'une application d'authentification).
 * Sans perte de données : trois colonnes vides ajoutées au compte ; down() les retire.
 */
final class Version20270102100000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Double authentification des comptes';
    }

    public function up(Schema $schema): void
    {
        $this->addSql('ALTER TABLE "user" ADD totp_secret VARCHAR(64) DEFAULT NULL');
        $this->addSql('ALTER TABLE "user" ADD totp_enabled_at TIMESTAMP(0) WITHOUT TIME ZONE DEFAULT NULL');
        $this->addSql('ALTER TABLE "user" ADD totp_last_step INT DEFAULT NULL');
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE "user" DROP totp_secret');
        $this->addSql('ALTER TABLE "user" DROP totp_enabled_at');
        $this->addSql('ALTER TABLE "user" DROP totp_last_step');
    }
}
