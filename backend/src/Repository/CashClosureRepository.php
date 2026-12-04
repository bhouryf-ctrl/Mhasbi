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
    public function findDuplicate(CashClosure $closure): ?CashClosure
    {
        if (null === $closure->getBusinessDate()) {
            return null;
        }

        $qb = $this->createQueryBuilder('c')
            ->where('c.cafe = :cafe')
            ->andWhere('c.register = :register')
            ->andWhere('c.businessDate = :date')
            ->andWhere('c.status = :validated')
            ->setParameter('cafe', $closure->getCafe())
            ->setParameter('register', $closure->getRegister())
            ->setParameter('date', $closure->getBusinessDate(), 'date_immutable')
            ->setParameter('validated', DocumentStatus::Validated)
            ->setMaxResults(1);
        if (null !== $closure->getId()) {
            $qb->andWhere('c.id <> :id')->setParameter('id', $closure->getId());
        }

        return $qb->getQuery()->getOneOrNullResult();
    }

    /** @return list<CashClosure> */
    public function forCafe(Cafe $cafe, ?DocumentStatus $status = null, int $limit = 50): array
    {
        $criteria = ['cafe' => $cafe];
        if (null !== $status) {
            $criteria['status'] = $status;
        }

        return $this->findBy($criteria, ['createdAt' => 'DESC'], $limit);
    }
}
