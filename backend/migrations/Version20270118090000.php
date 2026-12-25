<?php

declare(strict_types=1);

namespace DoctrineMigrations;

use Doctrine\DBAL\Schema\Schema;
use Doctrine\Migrations\AbstractMigration;

/**
 * Prix des formules selon l'activité, et photos lues par mois selon la formule (100 en Pro, 200 en Premium).
 * Épicerie, boutique et « autre activité » gardent le prix général. L'Essentiel n'est pas proposé aux restaurants.
 */
final class Version20270118090000 extends AbstractMigration
{
    /** Formule => activité => prix au mois en DT (l'année : 10 mois) ; null : pas proposée */
    private const PRICES = [
        'essentiel' => ['cafe' => 29, 'tea_room' => 29, 'restaurant' => null, 'bakery' => 29],
        'pro' => ['cafe' => 59, 'tea_room' => 69, 'restaurant' => 79, 'bakery' => 59],
        'complet' => ['cafe' => 99, 'tea_room' => 109, 'restaurant' => 129, 'bakery' => 99],
    ];

    public function getDescription(): string
    {
        return 'Prix des formules par activité, photos lues par mois';
    }

    public function up(Schema $schema): void
    {
        $this->addSql("ALTER TABLE plan ADD activity_prices JSON DEFAULT '{}' NOT NULL");
        $this->addSql('ALTER TABLE plan ADD photos_per_month INT DEFAULT NULL');
        $this->addSql('CREATE TABLE photo_usage (month VARCHAR(7) NOT NULL, photos INT NOT NULL, cafe_id INT NOT NULL, PRIMARY KEY (cafe_id, month))');
        $this->addSql('CREATE INDEX IDX_6ABA59C76710CC07 ON photo_usage (cafe_id)');
        $this->addSql('ALTER TABLE photo_usage ADD CONSTRAINT FK_6ABA59C76710CC07 FOREIGN KEY (cafe_id) REFERENCES cafe (id) ON DELETE CASCADE');
        foreach (self::PRICES as $code => $prices) {
            $map = array_map(static fn (?int $dt) => ['offered' => null !== $dt, 'monthlyPrice' => null === $dt ? null : $dt * 1000, 'yearlyPrice' => null === $dt ? null : $dt * 10_000], $prices);
            $this->addSql('UPDATE plan SET activity_prices = ? WHERE code = ?', [json_encode($map, \JSON_THROW_ON_ERROR), $code]);
        }
        $this->addSql("UPDATE plan SET photos_per_month = 100 WHERE code = 'pro'");
        $this->addSql("UPDATE plan SET photos_per_month = 200 WHERE code = 'complet'");
        // La phrase du Pro s'affiche pour toutes les activités (sauf si l'éditeur l'a déjà réécrite)
        $this->addSql('UPDATE plan SET tagline = ? WHERE code = ? AND tagline = ?', ['Pour un établissement avec une équipe en service.', 'pro', 'Pour le café avec une équipe en service.']);
    }

    public function down(Schema $schema): void
    {
        $this->addSql('UPDATE plan SET tagline = ? WHERE code = ? AND tagline = ?', ['Pour le café avec une équipe en service.', 'pro', 'Pour un établissement avec une équipe en service.']);
        $this->addSql('DROP TABLE photo_usage');
        $this->addSql('ALTER TABLE plan DROP activity_prices');
        $this->addSql('ALTER TABLE plan DROP photos_per_month');
    }
}
