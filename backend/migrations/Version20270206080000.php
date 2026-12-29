<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/** Ticket de caisse passé au bar ou en cuisine : ce qu'il y a à préparer, et ce qui est prêt. */
final class Version20270206080000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Ticket de caisse à préparer';
    }

    public function up(Schema $schema): void
    {
        $this->addSql('ALTER TABLE register_ticket ADD preparation JSON DEFAULT NULL');
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE register_ticket DROP preparation');
    }
}
