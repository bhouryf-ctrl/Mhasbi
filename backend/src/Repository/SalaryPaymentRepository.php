<?php

namespace App\Repository;

use App\Entity\Cafe;
use App\Entity\Employee;
use App\Entity\SalaryPayment;
use Doctrine\Bundle\DoctrineBundle\Repository\ServiceEntityRepository;
use Doctrine\Persistence\ManagerRegistry;

/**
 * @extends ServiceEntityRepository<SalaryPayment>
 */
class SalaryPaymentRepository extends ServiceEntityRepository
{
    public function __construct(ManagerRegistry $registry)
    {
        parent::__construct($registry, SalaryPayment::class);
    }

    /**
     * Versements retirés du salaire de ce mois. Pour un salarié parti ce mois-là, les parts d'avance
     * prévues après son départ sont comprises ; les mois suivants n'ont plus rien.
     *
     * @return list<SalaryPayment>
     */
    public function forMonth(Cafe $cafe, string $month, ?Employee $employee = null): array
    {
        $start = new \DateTimeImmutable($month.'-01');
        $query = $this->createQueryBuilder('p')->join('p.employee', 'e')
            ->where('p.cafe = :cafe AND (p.month = :month OR (p.month > :month AND e.leftOn >= :start AND e.leftOn < :end))')
            ->setParameter('cafe', $cafe)->setParameter('month', $month)
            ->setParameter('start', $start)->setParameter('end', $start->modify('+1 month'))
            ->orderBy('p.id', 'ASC');
        if (null !== $employee) {
            $query->andWhere('p.employee = :employee')->setParameter('employee', $employee);
        }

        return array_values(array_filter($query->getQuery()->getResult(), static fn (SalaryPayment $p) => $p->getCountedMonth() === $month));
    }
}
