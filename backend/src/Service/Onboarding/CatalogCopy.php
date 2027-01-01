<?php

namespace App\Service\Onboarding;

use App\Entity\Article;
use App\Entity\Cafe;
use App\Entity\Product;
use App\Service\Storage\DocumentStorage;
use Doctrine\ORM\EntityManagerInterface;
use Psr\Log\LoggerInterface;

/**
 * Reprend les articles, prix, recettes et produits d'un établissement dans un autre du même propriétaire.
 * C'est un point de départ : ensuite, chacun change de son côté. Le stock commence à zéro.
 */
final class CatalogCopy
{
    public function __construct(
        private readonly EntityManagerInterface $em,
        private readonly DocumentStorage $storage,
        private readonly LoggerInterface $logger,
    ) {
    }

    public function copy(Cafe $from, Cafe $to): void
    {
        $to->setSalesVatRate($from->getSalesVatRate())->setCategoryFamilies($from->getCategoryFamilies())->setDayEndsAt($from->getDayEndsAt());
        if (null !== $from->getSalesMode() && $to->allowsSalesMode($from->getSalesMode())) {
            $to->setSalesMode($from->getSalesMode());
        }
        $products = [];
        foreach ($this->em->getRepository(Product::class)->findBy(['cafe' => $from], ['id' => 'ASC']) as $product) {
            $copy = (new Product($to, $product->getName(), $product->getUnit()))->setContainerSize($product->getContainerSize())
                ->setMinThreshold($product->getMinThreshold())->setLeakTolerance($product->getLeakTolerance())->setShiftCheck($product->isShiftCheck());
            // Dernier prix d'achat connu : les marges se lisent dès le premier jour
            $copy->setLastCost($product->getLastCost());
            $this->em->persist($copy);
            $products[$product->getId()] = $copy;
        }
        /** @var array<int, Article> $articles copie, par numéro de l'article d'origine */
        $articles = [];
        foreach ($this->em->getRepository(Article::class)->findBy(['cafe' => $from], ['position' => 'ASC', 'id' => 'ASC']) as $article) {
            $copy = (new Article($to, $article->getName(), $article->getSalePrice()))->setVatRate($article->getVatRate())
                ->setDescription($article->getDescription())->setCategory($article->getCategory())->setPosition($article->getPosition())
                ->setVisibleOnMenu($article->isVisibleOnMenu())->setSoldByWeight($article->isSoldByWeight())->setStation($article->getStation())->setShortName($article->getShortName());
            foreach ($article->getRecipe() as $line) {
                $copy->setIngredient($products[$line->getProduct()->getId()], $line->getQuantity());
            }
            $copy->setPhoto($this->photo($article, $to));
            $this->em->persist($copy);
            $articles[$article->getId()] = $copy;
        }
        // Les numéros des copies sont connus : menus et prix selon l'heure désignent les articles du nouvel établissement
        $this->em->flush();
        foreach ($this->em->getRepository(Article::class)->findBy(['cafe' => $from]) as $article) {
            $articles[$article->getId()]->setOptions(array_map(static function (array $group) use ($articles): array {
                $choices = [];
                foreach ($group['choices'] as $choice) {
                    if (isset($choice['articleId'])) {
                        if (!isset($articles[$choice['articleId']])) {
                            continue;
                        }
                        $choice['articleId'] = $articles[$choice['articleId']]->getId();
                    }
                    $choices[] = $choice;
                }

                return ['choices' => $choices] + $group;
            }, $article->getOptions()));
        }
        $rules = [];
        foreach ($from->getPriceRules() as $rule) {
            $ids = array_values(array_filter(array_map(static fn (int $id) => ($articles[$id] ?? null)?->getId(), $rule['articles'])));
            // Une règle limitée à des articles disparus viserait toute la carte : elle n'est pas reprise
            if ([] === $rule['articles'] || [] !== $ids || [] !== $rule['categories']) {
                $rules[] = ['articles' => $ids] + $rule;
            }
        }
        $to->setPriceRules($rules);
        $this->em->flush();
    }

    /** Copie de la photo : la remplacer dans un établissement ne l'enlève pas de l'autre. */
    private function photo(Article $article, Cafe $to): ?string
    {
        if (null === $article->getPhoto()) {
            return null;
        }
        $path = (string) tempnam(sys_get_temp_dir(), 'photo');
        try {
            file_put_contents($path, $this->storage->read($article->getPhoto()));

            return $this->storage->store((int) $to->getId(), $path, pathinfo($article->getPhoto(), \PATHINFO_EXTENSION) ?: 'jpg');
        } catch (\Throwable $e) {
            $this->logger->warning('Photo d\'article non reprise : '.$e->getMessage());

            return null;
        } finally {
            @unlink($path);
        }
    }
}
