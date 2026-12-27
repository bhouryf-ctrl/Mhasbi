<?php

namespace App\Service\Billing;

use App\Entity\Cafe;
use App\Enum\Feature;
use App\Exception\BusinessRuleException;
use Doctrine\DBAL\Connection;

/**
 * Lectures automatiques par mois civil, selon la formule : chaque lecture est payante pour Mhasbi.
 * Deux compteurs : les photos (Plan::photosPerMonth) et, pour une formule qui lit les tickets de caisse sans
 * lire les factures, les tickets (Plan::ticketsPerMonth). Avec la lecture des photos, un ticket compte ses photos.
 * Un compteur ne baisse que si le service de lecture n'a pas répondu.
 */
final class PhotoAllowance
{
    /** Un long ticket se prend en plusieurs photos : jusqu'à trois, il compte pour un. */
    private const PAGES_PER_TICKET = 3;

    public function __construct(private readonly Connection $db)
    {
    }

    /** null : pas de limite */
    public function limit(Cafe $cafe, bool $ticket = false): ?int
    {
        if (!$cafe->isPlanActive()) {
            return null;
        }
        $plan = $cafe->getPlan();

        return self::countsTickets($cafe, $ticket) ? $plan->getTicketsPerMonth() ?? $plan->getPhotosPerMonth() : $plan->getPhotosPerMonth();
    }

    public function used(Cafe $cafe, bool $ticket = false): int
    {
        return (int) $this->db->fetchOne(sprintf('SELECT %s FROM photo_usage WHERE cafe_id = ? AND month = ?', self::column($cafe, $ticket)), [$cafe->getId(), self::month()]);
    }

    /** Réserve des photos avant la lecture ; faux si la limite du mois serait dépassée. */
    public function take(Cafe $cafe, int $photos, bool $ticket = false): bool
    {
        $limit = $this->limit($cafe, $ticket) ?? \PHP_INT_MAX;
        $units = self::units($cafe, $photos, $ticket);
        if ($units > $limit) {
            return false;
        }
        $column = self::column($cafe, $ticket);
        $counts = ['photos' => 0, 'tickets' => 0, $column => $units];

        // Une seule écriture conditionnelle : deux lectures simultanées ne dépassent pas la limite
        return 1 === (int) $this->db->executeStatement(
            sprintf('INSERT INTO photo_usage (cafe_id, month, photos, tickets) VALUES (:cafe, :month, :photos, :tickets)
             ON CONFLICT (cafe_id, month) DO UPDATE SET %1$s = photo_usage.%1$s + EXCLUDED.%1$s
             WHERE photo_usage.%1$s + EXCLUDED.%1$s <= :limit', $column),
            ['cafe' => $cafe->getId(), 'month' => self::month(), 'limit' => $limit] + $counts,
        );
    }

    public function giveBack(Cafe $cafe, int $photos, bool $ticket = false): void
    {
        $this->db->executeStatement(
            sprintf('UPDATE photo_usage SET %1$s = GREATEST(0, %1$s - ?) WHERE cafe_id = ? AND month = ?', self::column($cafe, $ticket)),
            [self::units($cafe, $photos, $ticket), $cafe->getId(), self::month()],
        );
    }

    /** Avant de relire un document : le motif est dit tout de suite, sans effacer ce qui est affiché. */
    public function assertAvailable(Cafe $cafe, int $photos, bool $ticket = false): void
    {
        $limit = $this->limit($cafe, $ticket);
        if (null !== $limit && $this->used($cafe, $ticket) + self::units($cafe, $photos, $ticket) > $limit) {
            throw new BusinessRuleException([sprintf(self::countsTickets($cafe, $ticket)
                ? 'Les %d tickets lus par mois de votre formule sont utilisés. Remplissez les champs à la main, ou choisissez une formule qui en comprend plus.'
                : 'Les %d photos lues par mois de votre formule sont utilisées. Remplissez les champs à la main, ou choisissez une formule qui en comprend plus.', $limit)]);
        }
    }

    /** Tickets comptés à part : la formule lit les tickets, pas les autres photos. */
    public static function countsTickets(Cafe $cafe, bool $ticket = true): bool
    {
        return $ticket && !$cafe->hasFeature(Feature::PhotoReading);
    }

    private static function units(Cafe $cafe, int $photos, bool $ticket): int
    {
        return self::countsTickets($cafe, $ticket) ? (int) ceil($photos / self::PAGES_PER_TICKET) : $photos;
    }

    private static function column(Cafe $cafe, bool $ticket): string
    {
        return self::countsTickets($cafe, $ticket) ? 'tickets' : 'photos';
    }

    private static function month(): string
    {
        return (new \DateTimeImmutable())->format('Y-m');
    }
}
