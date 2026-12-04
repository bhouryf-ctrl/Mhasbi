<?php

namespace App\Repository;

use App\Entity\ArticleAlias;
use App\Entity\Cafe;
use App\Service\Text;
use Doctrine\Bundle\DoctrineBundle\Repository\ServiceEntityRepository;
use Doctrine\Persistence\ManagerRegistry;

/**
 * @extends ServiceEntityRepository<ArticleAlias>
 */
class ArticleAliasRepository extends ServiceEntityRepository
{
    public function __construct(ManagerRegistry $registry)
    {
        parent::__construct($registry, ArticleAlias::class);
    }

    public function findFor(Cafe $cafe, string $label): ?ArticleAlias
    {
        return $this->findOneBy(['cafe' => $cafe, 'labelKey' => Text::key($label)]);
    }
}
