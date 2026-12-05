<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/**
 * Auto-generated Migration: Please modify to your needs!
 */
final class Version20261205104440 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Comptes multiples : rôles, compte lié au planning, résumé du soir, caisse comptée par';
    }

    public function up(Schema $schema): void
    {
        // this up() migration is auto-generated, please modify it to your needs
        $this->addSql('ALTER TABLE cash_closure ADD counted_by_id INT DEFAULT NULL');
        $this->addSql('ALTER TABLE cash_closure ADD CONSTRAINT FK_16EB9F8D7D70F0D2 FOREIGN KEY (counted_by_id) REFERENCES "user" (id) ON DELETE SET NULL NOT DEFERRABLE');
        $this->addSql('CREATE INDEX IDX_16EB9F8D7D70F0D2 ON cash_closure (counted_by_id)');
        $this->addSql('ALTER TABLE "user" ADD name VARCHAR(80) DEFAULT NULL');
        $this->addSql('ALTER TABLE "user" ADD active BOOLEAN DEFAULT true NOT NULL');
        $this->addSql('ALTER TABLE "user" ADD evening_summary BOOLEAN DEFAULT false NOT NULL');
        $this->addSql('ALTER TABLE "user" ADD employee_id INT DEFAULT NULL');
        $this->addSql('ALTER TABLE "user" ADD CONSTRAINT FK_8D93D6498C03F15C FOREIGN KEY (employee_id) REFERENCES employee (id) ON DELETE SET NULL NOT DEFERRABLE');
        $this->addSql('CREATE INDEX IDX_8D93D6498C03F15C ON "user" (employee_id)');
        // Le gérant unique d'avant devient propriétaire et reçoit le résumé du soir
        $this->addSql('UPDATE "user" SET roles = \'["ROLE_OWNER"]\', evening_summary = true WHERE cafe_id IS NOT NULL');
    }

    public function down(Schema $schema): void
    {
        // this down() migration is auto-generated, please modify it to your needs
        $this->addSql('ALTER TABLE cash_closure DROP CONSTRAINT FK_16EB9F8D7D70F0D2');
        $this->addSql('DROP INDEX IDX_16EB9F8D7D70F0D2');
        $this->addSql('ALTER TABLE cash_closure DROP counted_by_id');
        $this->addSql('ALTER TABLE "user" DROP CONSTRAINT FK_8D93D6498C03F15C');
        $this->addSql('DROP INDEX IDX_8D93D6498C03F15C');
        $this->addSql('ALTER TABLE "user" DROP name');
        $this->addSql('ALTER TABLE "user" DROP active');
        $this->addSql('ALTER TABLE "user" DROP evening_summary');
        $this->addSql('ALTER TABLE "user" DROP employee_id');
        $this->addSql('UPDATE "user" SET roles = \'["ROLE_MANAGER"]\' WHERE cafe_id IS NOT NULL');
    }
}
