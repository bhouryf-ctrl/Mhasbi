<?php

namespace App\Service\Analytics;

use App\Entity\Cafe;
use App\Entity\SaleLine;
use App\Enum\DocumentStatus;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Les articles les plus vendus, pour la première rangée de la caisse et de la prise de commande.
 * Comptés sur les 4 dernières semaines complètes : la rangée ne change qu'une fois par semaine, le lundi,
 * et l'équipe retient les places.
 */
final class BestSellers
{
    private const WEEKS = 4;
    /** Vendu au poids : la quantité est en grammes, une vente courante en compte 500 */
    private const PORTION = 500;

    public function __construct(private readonly EntityManagerInterface $em)
    {
    }

    /** @return array<int, int> rang (1 : le plus vendu) par article */
    public function ranks(Cafe $cafe, int $limit = 12): array
    {
        $monday = $cafe->businessDay()->setTime(0, 0)->modify('monday this week');
        $rows = $this->em->createQueryBuilder()
            ->select('a.id AS id', 'a.soldByWeight AS weighed', 'SUM(l.quantity) AS qty')
            ->from(SaleLine::class, 'l')->join('l.closure', 'c')->join('l.article', 'a')
            ->where('c.cafe = :cafe AND c.status != :reading AND c.businessDate >= :from AND c.businessDate < :monday')
            ->setParameter('cafe', $cafe)->setParameter('reading', DocumentStatus::Reading)
            ->setParameter('from', $monday->modify('-'.self::WEEKS.' weeks'))->setParameter('monday', $monday)
            ->groupBy('a.id', 'a.soldByWeight')
            ->getQuery()->getArrayResult();
        $sold = [];
        foreach ($rows as $r) {
            $sold[(int) $r['id']] = (int) $r['qty'] / ($r['weighed'] ? self::PORTION : 1);
        }
        $sold = array_filter($sold, static fn (int|float $q) => $q > 0);
        // À égalité, l'ordre reste le même d'une fois à l'autre
        uksort($sold, static fn (int $x, int $y) => [$sold[$y], $x] <=> [$sold[$x], $y]);
        $ranks = [];
        foreach (\array_slice(array_keys($sold), 0, $limit) as $i => $id) {
            $ranks[$id] = $i + 1;
        }

        return $ranks;
    }
}
