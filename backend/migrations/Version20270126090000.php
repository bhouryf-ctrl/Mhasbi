<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/** Une formule peut ouvrir une fonction en plus à certaines activités : la caisse dès l'Essentiel pour les boulangeries et les boutiques. */
final class Version20270126090000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Fonctions ouvertes en plus selon l\'activité ; caisse en Essentiel pour boulangerie et boutique';
    }

    public function up(Schema $schema): void
    {
        $this->addSql("ALTER TABLE plan ADD extra_features JSON DEFAULT '{}' NOT NULL");
        $this->addSql('UPDATE plan SET extra_features = ? WHERE code = ?', ['{"bakery":["register"],"shop":["register"]}', 'essentiel']);
    }

    public function down(Schema $schema): void
    {
        $this->addSql('ALTER TABLE plan DROP extra_features');
    }
}
