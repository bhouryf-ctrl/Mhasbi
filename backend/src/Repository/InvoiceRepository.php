<?php

namespace App\Repository;

use App\Entity\Cafe;
use App\Entity\Invoice;
use App\Enum\DocumentStatus;
use Doctrine\Bundle\DoctrineBundle\Repository\ServiceEntityRepository;
use Doctrine\Persistence\ManagerRegistry;

/**
 * @extends ServiceEntityRepository<Invoice>
 */
class InvoiceRepository extends ServiceEntityRepository
{
    public function __construct(ManagerRegistry $registry)
    {
        parent::__construct($registry, Invoice::class);
    }

    /** Une autre facture validée du même fournisseur avec le même numéro. */
    public function findDuplicate(Invoice $invoice): ?Invoice
    {
        if (null === $invoice->getSupplier() || null === $invoice->getNumber()) {
            return null;
        }

        $qb = $this->createQueryBuilder('i')
            ->where('i.supplier = :supplier')
            ->andWhere('LOWER(i.number) = LOWER(:number)')
            ->andWhere('i.status = :validated')
            ->setParameter('supplier', $invoice->getSupplier())
            ->setParameter('number', $invoice->getNumber())
            ->setParameter('validated', DocumentStatus::Validated)
            ->setMaxResults(1);
        if (null !== $invoice->getId()) {
            $qb->andWhere('i.id <> :id')->setParameter('id', $invoice->getId());
        }

        return $qb->getQuery()->getOneOrNullResult();
    }

    /** @return list<Invoice> */
    public function forCafe(Cafe $cafe, ?DocumentStatus $status = null, int $limit = 50, int $offset = 0): array
    {
        $criteria = ['cafe' => $cafe];
        if (null !== $status) {
            $criteria['status'] = $status;
        }

        return $this->findBy($criteria, ['createdAt' => 'DESC'], $limit, $offset);
    }
}
