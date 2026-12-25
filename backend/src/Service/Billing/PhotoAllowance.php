<?php

namespace App\Service\Billing;

use App\Entity\Cafe;
use App\Exception\BusinessRuleException;
use Doctrine\DBAL\Connection;

/**
 * Photos lues automatiquement par mois civil, selon la formule (Plan::photosPerMonth) : chaque lecture
 * est payante pour Mhasbi. Le compteur ne baisse que si le service de lecture n'a pas répondu.
 */
final class PhotoAllowance
{
    public function __construct(private readonly Connection $db)
    {
    }

    /** null : pas de limite */
    public function limit(Cafe $cafe): ?int
    {
        return $cafe->isPlanActive() ? $cafe->getPlan()->getPhotosPerMonth() : null;
    }

    public function used(Cafe $cafe): int
    {
        return (int) $this->db->fetchOne('SELECT photos FROM photo_usage WHERE cafe_id = ? AND month = ?', [$cafe->getId(), self::month()]);
    }

    /** Réserve des photos avant la lecture ; faux si la limite du mois serait dépassée. */
    public function take(Cafe $cafe, int $photos): bool
    {
        $limit = $this->limit($cafe) ?? \PHP_INT_MAX;
        if ($photos > $limit) {
            return false;
        }

        // Une seule écriture conditionnelle : deux lectures simultanées ne dépassent pas la limite
        return 1 === (int) $this->db->executeStatement(
            'INSERT INTO photo_usage (cafe_id, month, photos) VALUES (:cafe, :month, :photos)
             ON CONFLICT (cafe_id, month) DO UPDATE SET photos = photo_usage.photos + EXCLUDED.photos
             WHERE photo_usage.photos + EXCLUDED.photos <= :limit',
            ['cafe' => $cafe->getId(), 'month' => self::month(), 'photos' => $photos, 'limit' => $limit],
        );
    }

    public function giveBack(Cafe $cafe, int $photos): void
    {
        $this->db->executeStatement('UPDATE photo_usage SET photos = GREATEST(0, photos - ?) WHERE cafe_id = ? AND month = ?', [$photos, $cafe->getId(), self::month()]);
    }

    /** Avant de relire un document : le motif est dit tout de suite, sans effacer ce qui est affiché. */
    public function assertAvailable(Cafe $cafe, int $photos): void
    {
        $limit = $this->limit($cafe);
        if (null !== $limit && $this->used($cafe) + $photos > $limit) {
            throw new BusinessRuleException([sprintf('Les %d photos lues par mois de votre formule sont utilisées. Remplissez les champs à la main, ou choisissez une formule qui en comprend plus.', $limit)]);
        }
    }

    private static function month(): string
    {
        return (new \DateTimeImmutable())->format('Y-m');
    }
}
