<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/** Additions encaissées sans internet : la référence du téléphone évite d'encaisser deux fois. */
final class Version20270202090000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Tables sans internet';
    }

    public function up(Schema $schema): void
    {
        $this->addSql('ALTER TABLE table_order ADD pay_ref VARCHAR(40) DEFAULT NULL');
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE table_order DROP pay_ref');
    }
}
