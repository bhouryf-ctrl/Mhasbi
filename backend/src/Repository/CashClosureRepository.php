<?php

namespace App\Repository;

use App\Entity\Cafe;
use App\Entity\CashClosure;
use App\Enum\DocumentStatus;
use Doctrine\Bundle\DoctrineBundle\Repository\ServiceEntityRepository;
use Doctrine\Persistence\ManagerRegistry;

/**
 * @extends ServiceEntityRepository<CashClosure>
 */
class CashClosureRepository extends ServiceEntityRepository
{
    public function __construct(ManagerRegistry $registry)
    {
        parent::__construct($registry, CashClosure::class);
    }

    /** Une autre clôture validée pour la même caisse et le même jour. */
    /**
     * Bordereau de la même caisse, le même jour, dans l'un des statuts donnés (validé par défaut).
     *
     * @param list<DocumentStatus> $statuses
     */
    public function findDuplicate(CashClosure $closure, array $statuses = [DocumentStatus::Validated]): ?CashClosure
    {
        if (null === $closure->getBusinessDate()) {
            return null;
        }

        $qb = $this->createQueryBuilder('c')
            ->where('c.cafe = :cafe')
            // « Soir », « soir » et « SOIR » sont la même caisse
            ->andWhere('LOWER(TRIM(c.register)) = :register')
            ->andWhere('c.businessDate = :date')
            ->andWhere('c.status IN (:statuses)')
            ->setParameter('cafe', $closure->getCafe())
            ->setParameter('register', mb_strtolower(trim((string) $closure->getRegister())))
            ->setParameter('date', $closure->getBusinessDate(), 'date_immutable')
            ->setParameter('statuses', $statuses)
            ->setMaxResults(1);
        if (null !== $closure->getId()) {
            $qb->andWhere('c.id <> :id')->setParameter('id', $closure->getId());
        }

        return $qb->getQuery()->getOneOrNullResult();
    }

    /** @return list<CashClosure> */
    public function forCafe(Cafe $cafe, ?DocumentStatus $status = null, int $limit = 50, int $offset = 0): array
    {
        $criteria = ['cafe' => $cafe];
        if (null !== $status) {
            $criteria['status'] = $status;
        }

        return $this->findBy($criteria, ['createdAt' => 'DESC'], $limit, $offset);
    }
}
