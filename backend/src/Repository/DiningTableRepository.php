<?php

namespace App\Repository;

use App\Entity\Cafe;
use App\Entity\DiningTable;
use Doctrine\Bundle\DoctrineBundle\Repository\ServiceEntityRepository;
use Doctrine\Persistence\ManagerRegistry;

/** @extends ServiceEntityRepository<DiningTable> */
final class DiningTableRepository extends ServiceEntityRepository
{
    public function __construct(ManagerRegistry $registry)
    {
        parent::__construct($registry, DiningTable::class);
    }

    /** @return list<DiningTable> toutes les tables, retirées comprises, par numéro */
    public function allFor(Cafe $cafe): array
    {
        return $this->findBy(['cafe' => $cafe], ['number' => 'ASC']);
    }

    /** @return list<DiningTable> */
    public function activeFor(Cafe $cafe): array
    {
        return $this->findBy(['cafe' => $cafe, 'active' => true], ['number' => 'ASC']);
    }
}
