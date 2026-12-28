<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/** Article indisponible : choisi à la main (pour aujourd'hui ou jusqu'à nouvel ordre), ou d'après le stock si le propriétaire le demande. */
final class Version20270130090000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Articles indisponibles, grisés sur la carte';
    }

    public function up(Schema $schema): void
    {
        $this->addSql('ALTER TABLE article ADD sold_out BOOLEAN DEFAULT false NOT NULL');
        $this->addSql('ALTER TABLE article ADD sold_out_on DATE DEFAULT NULL');
        $this->addSql('ALTER TABLE article ADD stock_ignored_after INT DEFAULT NULL');
        $this->addSql('ALTER TABLE cafe ADD stock_hides_articles BOOLEAN DEFAULT false NOT NULL');
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE article DROP sold_out');
        $this->addSql('ALTER TABLE article DROP sold_out_on');
        $this->addSql('ALTER TABLE article DROP stock_ignored_after');
        $this->addSql('ALTER TABLE cafe DROP stock_hides_articles');
    }
}
