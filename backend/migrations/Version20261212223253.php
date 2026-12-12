<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/**
 * Auto-generated Migration: Please modify to your needs!
 */
final class Version20261212223253 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Back-office : fonctionnalités par établissement, version des réglages de départ, mot de passe provisoire à changer';
    }

    public function up(Schema $schema): void
    {
        $this->addSql('ALTER TABLE cafe ADD disabled_features JSON DEFAULT \'[]\' NOT NULL');
        $this->addSql('ALTER TABLE cafe ADD defaults_version INT DEFAULT 0 NOT NULL');
        $this->addSql('ALTER TABLE "user" ADD must_change_password BOOLEAN DEFAULT false NOT NULL');
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE cafe DROP disabled_features');
        $this->addSql('ALTER TABLE cafe DROP defaults_version');
        $this->addSql('ALTER TABLE "user" DROP must_change_password');
    }
}
