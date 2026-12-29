<?php

namespace App\Repository;

use App\Entity\Article;
use App\Entity\Cafe;
use App\Service\Text;
use Doctrine\Bundle\DoctrineBundle\Repository\ServiceEntityRepository;
use Doctrine\Persistence\ManagerRegistry;

/**
 * @extends ServiceEntityRepository<Article>
 */
class ArticleRepository extends ServiceEntityRepository
{
    public function __construct(ManagerRegistry $registry)
    {
        parent::__construct($registry, Article::class);
    }

    /** @return list<Article> */
    public function forCafe(Cafe $cafe): array
    {
        return $this->findBy(['cafe' => $cafe], ['category' => 'ASC', 'position' => 'ASC', 'name' => 'ASC']);
    }

    /**
     * Charge d'un coup les articles, leurs recettes et les produits de celles-ci : les calculs qui parcourent les ventes
     * n'interrogent alors plus la base article par article.
     */
    public function warmUp(Cafe $cafe): void
    {
        $this->createQueryBuilder('a')->addSelect('r', 'p')
            ->leftJoin('a.recipe', 'r')->leftJoin('r.product', 'p')
            ->where('a.cafe = :cafe')->setParameter('cafe', $cafe)->getQuery()->getResult();
    }

    /** @return list<Article> articles visibles sur le menu public, dans l'ordre d'affichage */
    public function menuFor(Cafe $cafe): array
    {
        return $this->findBy(['cafe' => $cafe, 'visibleOnMenu' => true], ['category' => 'ASC', 'position' => 'ASC', 'name' => 'ASC']);
    }

    public function findByLabel(Cafe $cafe, string $label): ?Article
    {
        $key = Text::key($label);
        foreach ($this->findBy(['cafe' => $cafe]) as $article) {
            if (Text::key($article->getName()) === $key) {
                return $article;
            }
        }

        return null;
    }
}
