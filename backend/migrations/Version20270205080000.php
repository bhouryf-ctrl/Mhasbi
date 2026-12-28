<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/** Plusieurs établissements pour un propriétaire : le compte d'un établissement ajouté renvoie au compte principal. */
final class Version20270205080000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Plusieurs établissements dans un compte';
    }

    public function up(Schema $schema): void
    {
        $this->addSql('ALTER TABLE "user" ADD main_id INT DEFAULT NULL');
        $this->addSql('CREATE INDEX IDX_8D93D649627EA78A ON "user" (main_id)');
        $this->addSql('ALTER TABLE "user" ADD CONSTRAINT FK_8D93D649627EA78A FOREIGN KEY (main_id) REFERENCES "user" (id) ON DELETE CASCADE NOT DEFERRABLE');
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE "user" DROP CONSTRAINT FK_8D93D649627EA78A');
        $this->addSql('DROP INDEX IDX_8D93D649627EA78A');
        $this->addSql('ALTER TABLE "user" DROP main_id');
    }
}
