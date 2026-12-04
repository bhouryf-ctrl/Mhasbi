<?php

namespace App\Repository;

use App\Entity\Cafe;
use App\Entity\Product;
use Doctrine\Bundle\DoctrineBundle\Repository\ServiceEntityRepository;
use Doctrine\Persistence\ManagerRegistry;

/**
 * @extends ServiceEntityRepository<Product>
 */
class ProductRepository extends ServiceEntityRepository
{
    public function __construct(ManagerRegistry $registry)
    {
        parent::__construct($registry, Product::class);
    }

    /** @return list<Product> */
    public function forCafe(Cafe $cafe): array
    {
        return $this->findBy(['cafe' => $cafe], ['name' => 'ASC']);
    }

    /** @return list<Product> produits sous leur seuil minimum */
    public function belowThreshold(Cafe $cafe): array
    {
        return $this->createQueryBuilder('p')
            ->where('p.cafe = :cafe')
            ->andWhere('p.minThreshold > 0')
            ->andWhere('p.quantity < p.minThreshold')
            ->setParameter('cafe', $cafe)
            ->orderBy('p.name')
            ->getQuery()->getResult();
    }
}
