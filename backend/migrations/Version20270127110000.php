<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/**
 * Ticket d'une autre caisse : numéro, journée imprimée et certitude de lecture, pour reconnaître un doublon ou un mauvais jour ;
 * comparaison avec le comptage ; jetons payés pour la lecture.
 */
final class Version20270127110000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Ticket de caisse : numéro, date imprimée, certitude de lecture, comparaison avec le comptage';
    }

    public function up(Schema $schema): void
    {
        $this->addSql('ALTER TABLE cash_closure ADD ticket_number VARCHAR(40) DEFAULT NULL');
        $this->addSql('ALTER TABLE cash_closure ADD ticket_date DATE DEFAULT NULL');
        $this->addSql("ALTER TABLE cash_closure ADD confidence JSON DEFAULT '{}' NOT NULL");
        $this->addSql('ALTER TABLE cash_closure ADD ticket_check JSON DEFAULT NULL');
        $this->addSql('ALTER TABLE cash_closure ADD input_tokens INT DEFAULT NULL');
        $this->addSql('ALTER TABLE cash_closure ADD output_tokens INT DEFAULT NULL');
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE cash_closure DROP ticket_number');
        $this->addSql('ALTER TABLE cash_closure DROP ticket_date');
        $this->addSql('ALTER TABLE cash_closure DROP confidence');
        $this->addSql('ALTER TABLE cash_closure DROP ticket_check');
        $this->addSql('ALTER TABLE cash_closure DROP input_tokens');
        $this->addSql('ALTER TABLE cash_closure DROP output_tokens');
    }
}
