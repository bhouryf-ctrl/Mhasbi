<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/**
 * Formules des cafés et des salons de thé :
 * - planning dès l'Essentiel ; caisse et lecture du ticket dès l'Essentiel pour un salon de thé ;
 * - comptabilité générale en Premium. Les clients déjà en Pro (en cours, prévu ou demandé) la gardent.
 */
final class Version20270202090000 extends AbstractMigration
{
    public function getDescription(): string
    {
        return 'Formules café et salon de thé : planning et caisse en Essentiel, comptabilité en Premium (gardée par les clients Pro)';
    }

    public function up(Schema $schema): void
    {
        $this->addSql("ALTER TABLE plan ADD without_features JSON DEFAULT '{}' NOT NULL");
        $this->addSql("ALTER TABLE cafe ADD kept_features JSON DEFAULT '{}' NOT NULL");
        // Seulement si la comptabilité est encore dans le Pro : un choix de l'éditeur n'est pas remplacé
        $this->addSql("UPDATE cafe SET kept_features = '{\"pro\":[\"accounting\"]}' WHERE business_type IN ('cafe', 'tea_room') AND EXISTS (
            SELECT 1 FROM plan p WHERE p.code = 'pro' AND jsonb_exists(p.features::jsonb, 'accounting')
            AND (p.id = cafe.plan_id OR p.id = cafe.next_plan_id OR EXISTS (SELECT 1 FROM subscription_request r WHERE r.cafe_id = cafe.id AND r.plan_id = p.id AND r.status = 'pending')))");
        $this->addSql("UPDATE plan SET without_features = '{\"cafe\":[\"accounting\"],\"tea_room\":[\"accounting\"]}' WHERE code = 'pro'");
        $this->extra('essentiel', 'cafe', ['planning']);
        $this->extra('essentiel', 'tea_room', ['ticket_reading', 'register', 'planning']);
        $this->extra('pro', 'cafe', ['planning']);
        $this->extra('pro', 'tea_room', ['planning']);
    }

    public function down(Schema $schema): void
    {
        $this->addSql("UPDATE plan SET extra_features = (extra_features::jsonb - 'tea_room')::json WHERE code IN ('essentiel', 'pro')");
        $this->addSql("UPDATE plan SET extra_features = jsonb_set(extra_features::jsonb, '{cafe}', (extra_features::jsonb->'cafe') - 'planning')::json WHERE code IN ('essentiel', 'pro') AND extra_features::jsonb->'cafe' IS NOT NULL");
        $this->addSql('ALTER TABLE cafe DROP kept_features');
        $this->addSql('ALTER TABLE plan DROP without_features');
    }

    /** @param list<string> $features */
    private function extra(string $plan, string $activity, array $features): void
    {
        foreach ($features as $feature) {
            $this->addSql(sprintf("UPDATE plan SET extra_features = jsonb_set(extra_features::jsonb, '{%1\$s}', COALESCE(extra_features::jsonb->'%1\$s', '[]') || '[\"%2\$s\"]')::json
                WHERE code = '%3\$s' AND NOT jsonb_exists(COALESCE(extra_features::jsonb->'%1\$s', '[]'), '%2\$s')", $activity, $feature, $plan));
        }
    }
}
