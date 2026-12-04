<?php

namespace App\Repository;

use App\Entity\Supplier;
use App\Entity\SupplierMapping;
use App\Service\Text;
use Doctrine\Bundle\DoctrineBundle\Repository\ServiceEntityRepository;
use Doctrine\Persistence\ManagerRegistry;

/**
 * @extends ServiceEntityRepository<SupplierMapping>
 */
class SupplierMappingRepository extends ServiceEntityRepository
{
    public function __construct(ManagerRegistry $registry)
    {
        parent::__construct($registry, SupplierMapping::class);
    }

    public function findFor(Supplier $supplier, string $designation): ?SupplierMapping
    {
        return $this->findOneBy(['supplier' => $supplier, 'designationKey' => Text::key($designation)]);
    }
}
