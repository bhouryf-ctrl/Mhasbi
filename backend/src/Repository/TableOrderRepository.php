<?php

namespace App\Repository;

use App\Entity\Cafe;
use App\Entity\DiningTable;
use App\Entity\TableOrder;
use App\Enum\OrderStatus;
use Doctrine\Bundle\DoctrineBundle\Repository\ServiceEntityRepository;
use Doctrine\Persistence\ManagerRegistry;

/** @extends ServiceEntityRepository<TableOrder> */
final class TableOrderRepository extends ServiceEntityRepository
{
    public function __construct(ManagerRegistry $registry)
    {
        parent::__construct($registry, TableOrder::class);
    }

    /**
     * Commandes à traiter (envoyées, en préparation) puis celles du jour, plus récentes d'abord.
     *
     * @param list<OrderStatus> $statuses vide = toutes
     *
     * @return list<TableOrder>
     */
    public function forCafe(Cafe $cafe, array $statuses = [], ?\DateTimeImmutable $since = null, int $limit = 100): array
    {
        // D'abord les commandes (la limite porte sur elles), puis leurs lignes en une requête
        $qb = $this->createQueryBuilder('o')
            ->select('o.id')
            ->where('o.cafe = :cafe')
            ->setParameter('cafe', $cafe)
            ->orderBy('o.createdAt', 'DESC')
            ->addOrderBy('o.id', 'DESC')
            ->setMaxResults($limit);
        if ([] !== $statuses) {
            $qb->andWhere('o.status IN (:statuses)')->setParameter('statuses', $statuses);
        }
        if (null !== $since) {
            $qb->andWhere('o.createdAt >= :since')->setParameter('since', $since);
        }
        $ids = $qb->getQuery()->getSingleColumnResult();
        if ([] === $ids) {
            return [];
        }

        return $this->createQueryBuilder('o')
            ->addSelect('l')
            ->leftJoin('o.lines', 'l')
            ->where('o.id IN (:ids)')
            ->setParameter('ids', $ids)
            ->orderBy('o.createdAt', 'DESC')
            ->addOrderBy('o.id', 'DESC')
            ->addOrderBy('l.id', 'ASC')
            ->getQuery()->getResult();
    }

    /** @return array<int, int> table => commandes envoyées pas encore traitées */
    public function pendingCountByTable(Cafe $cafe): array
    {
        $rows = $this->createQueryBuilder('o')
            ->select('IDENTITY(o.diningTable) AS t, COUNT(o.id) AS n')
            ->where('o.cafe = :cafe')
            ->andWhere('o.status = :status')
            ->setParameter('cafe', $cafe)
            ->andWhere('o.diningTable IS NOT NULL')
            ->setParameter('status', OrderStatus::Pending)
            ->groupBy('o.diningTable')
            ->getQuery()->getArrayResult();

        return array_column(array_map(static fn (array $r) => ['t' => (int) $r['t'], 'n' => (int) $r['n']], $rows), 'n', 't');
    }

    /** Commandes envoyées depuis cette table et pas encore traitées : freine les envois en rafale */
    /**
     * Commandes en attente envoyées avant cette date.
     *
     * @return list<TableOrder>
     */
    public function pendingSince(Cafe $cafe, \DateTimeImmutable $before): array
    {
        return $this->createQueryBuilder('o')
            ->where('o.cafe = :cafe')
            ->andWhere('o.status = :status')
            ->andWhere('o.createdAt < :before')
            ->setParameter('cafe', $cafe)
            ->setParameter('status', OrderStatus::Pending)
            ->setParameter('before', $before)
            ->getQuery()->getResult();
    }

    public function countPendingAt(DiningTable $table): int
    {
        return (int) $this->createQueryBuilder('o')
            ->select('COUNT(o.id)')
            ->where('o.diningTable = :table')
            ->andWhere('o.status = :status')
            ->setParameter('table', $table)
            ->setParameter('status', OrderStatus::Pending)
            ->getQuery()->getSingleScalarResult();
    }

    /**
     * Dernières commandes à emporter ou livrées de ce téléphone, la plus récente d'abord.
     *
     * @return list<array{customerName: ?string, address: ?string}>
     */
    public function awayOf(Cafe $cafe, string $phone): array
    {
        return $this->createQueryBuilder('o')
            ->select('o.customerName', 'o.address')
            ->where('o.cafe = :cafe AND o.away IS NOT NULL AND o.customerPhone = :phone AND o.status IN (:done)')
            ->setParameter('cafe', $cafe)->setParameter('phone', $phone)
            ->setParameter('done', [OrderStatus::Validated, OrderStatus::Served])
            ->orderBy('o.id', 'DESC')->setMaxResults(50)
            ->getQuery()->getArrayResult();
    }

    /** @return list<string> livreurs des dernières semaines, le plus récent d'abord */
    public function lastCouriers(Cafe $cafe): array
    {
        return array_column($this->createQueryBuilder('o')
            ->select('o.courier AS name', 'MAX(o.id) AS last')
            ->where('o.cafe = :cafe AND o.courier IS NOT NULL AND o.createdAt >= :since')
            ->setParameter('cafe', $cafe)->setParameter('since', new \DateTimeImmutable('-30 days'))
            ->groupBy('o.courier')->orderBy('last', 'DESC')->setMaxResults(6)
            ->getQuery()->getArrayResult(), 'name');
    }

    public function lastTicketNumber(Cafe $cafe): int
    {
        return (int) $this->createQueryBuilder('o')
            ->select('MAX(o.ticketNumber)')
            ->where('o.cafe = :cafe')
            ->setParameter('cafe', $cafe)
            ->getQuery()->getSingleScalarResult();
    }
}
