<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/**
 * Nouvelle grille des formules : la comptabilité générale et les analyses des ventes entrent dans Pro et Premium ;
 * Pro passe à 69 DT (690 DT l'an), Premium à 99 DT (990 DT l'an), Essentiel reste à 29 DT.
 * Sans perte de données : seules les lignes de la table plan changent ; down() remet l'ancienne grille.
 */
final class Version20270102090000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Formules : comptabilité générale et analyses dans Pro et Premium, nouveaux prix';
    }

    public function up(Schema $schema): void
    {
        foreach (['accounting', 'analytics'] as $feature) {
            $this->addSql(sprintf("UPDATE plan SET features = (features::jsonb || '[\"%s\"]'::jsonb)::json WHERE code IN ('pro', 'complet') AND NOT jsonb_exists(features::jsonb, '%s')", $feature, $feature));
        }
        $this->addSql("UPDATE plan SET monthly_price = 69000, yearly_price = 690000 WHERE code = 'pro' AND monthly_price = 59000 AND yearly_price = 590000");
        $this->addSql("UPDATE plan SET monthly_price = 99000, yearly_price = 990000 WHERE code = 'complet' AND monthly_price = 89000 AND yearly_price = 890000");
    }

    public function down(Schema $schema): void
    {
        $this->addSql("UPDATE plan SET features = (features::jsonb - 'accounting' - 'analytics')::json");
        $this->addSql("UPDATE plan SET monthly_price = 59000, yearly_price = 590000 WHERE code = 'pro' AND monthly_price = 69000 AND yearly_price = 690000");
        $this->addSql("UPDATE plan SET monthly_price = 89000, yearly_price = 890000 WHERE code = 'complet' AND monthly_price = 99000 AND yearly_price = 990000");
    }
}
