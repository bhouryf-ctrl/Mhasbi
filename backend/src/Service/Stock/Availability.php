<?php

namespace App\Service\Stock;

use App\Entity\Article;
use App\Entity\Cafe;
use App\Entity\Product;
use App\Entity\StockCount;
use App\Entity\StockMovement;
use App\Entity\TableOrder;
use App\Enum\MovementType;
use App\Exception\BusinessRuleException;
use App\Service\Menu\MenuParts;
use App\Service\Menu\WeightPortions;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Ce qui peut encore se vendre : un article indisponible reste sur la carte, grisé, sans pouvoir être commandé.
 * Le gérant le choisit à la main ; le stock le décide aussi, si le propriétaire l'a demandé (Cafe::stockHidesArticles).
 *
 * Le stock ne parle que s'il est tenu : un produit jamais compté ni acheté ne dit rien, et un stock négatif
 * (facture d'achat pas encore saisie) non plus.
 */
final class Availability
{
    public function __construct(private readonly EntityManagerInterface $em, private readonly MenuParts $menus)
    {
    }

    /**
     * @param list<Article> $articles du même établissement
     *
     * @return array<int, array{unavailable: bool, by: ?string, today: bool, missing: list<string>, kept: bool}> par article ;
     *                    by : « manual » ou « stock » ; today : revient demain ; missing : produits qui manquent, même quand
     *                    le stock ne grise rien ; kept : remis en vente par le gérant malgré le stock
     */
    public function of(Cafe $cafe, array $articles): array
    {
        $linked = [] === $articles ? [] : array_merge(...array_map(MenuParts::ids(...), $articles));
        $known = array_map(static fn (Article $a) => $a->getId(), $articles);
        $out = $this->states($cafe, [...$articles, ...array_values($this->menus->linked($cafe, array_diff($linked, $known)))]);
        // Un menu manque quand un choix obligatoire n'a plus rien à proposer
        foreach ($articles as $menu) {
            $state = &$out[$menu->getId()];
            foreach ([] === MenuParts::ids($menu) || $state['unavailable'] ? [] : $menu->getOptions() as $group) {
                $left = array_filter($group['choices'], static fn (array $c) => !isset($c['articleId']) || !($out[$c['articleId']]['unavailable'] ?? true));
                if ($group['required'] && [] === $left) {
                    $state = ['unavailable' => true, 'by' => 'stock', 'missing' => [...$state['missing'], ...array_column($group['choices'], 'name')]] + $state;
                    break;
                }
            }
            unset($state);
        }

        return $out;
    }

    /**
     * Choix proposés à la commande : dans un menu, sans les articles indisponibles.
     *
     * @param array<int, array{unavailable: bool}> $states résultat de of()
     *
     * @return list<array{name: string, multiple: bool, required: bool, choices: list<array{name: string, price: int, articleId?: int}>}>
     */
    public function offered(Article $article, array $states): array
    {
        return array_values(array_filter(array_map(static fn (array $g) => ['choices' => array_values(array_filter($g['choices'],
            static fn (array $c) => !isset($c['articleId']) || !($states[$c['articleId']]['unavailable'] ?? true)))] + $g, $article->getOptions()),
            static fn (array $g) => [] !== $g['choices']));
    }

    /**
     * @param list<Article> $articles
     *
     * @return array<int, array{unavailable: bool, by: ?string, today: bool, missing: list<string>, kept: bool}>
     */
    private function states(Cafe $cafe, array $articles): array
    {
        $this->loadRecipes($articles);
        $short = [];
        foreach ($articles as $article) {
            foreach ($article->getRecipe() as $line) {
                $product = $line->getProduct();
                if ($product->getQuantity() >= 0 && $product->getQuantity() < $line->getQuantity() * self::smallestSale($article)) {
                    $short[$article->getId()][$product->getId()] = $product;
                }
            }
        }
        $products = [];
        foreach ($short as $list) {
            $products += $list;
        }
        $tracked = $this->tracked($products);
        $out = [];
        foreach ($articles as $article) {
            $missing = array_intersect_key($short[$article->getId()] ?? [], $tracked);
            $kept = [] !== $missing && $this->isKept($article, $missing);
            $manual = $article->isSoldOut($cafe->businessDay());
            $stock = $cafe->stockHidesArticles() && [] !== $missing && !$kept;
            $out[$article->getId()] = [
                'unavailable' => $manual || $stock,
                'by' => $manual ? 'manual' : ($stock ? 'stock' : null),
                'today' => $manual && null !== $article->getSoldOutOn(),
                'missing' => array_values(array_map(static fn (Product $p) => $p->getName(), $missing)),
                'kept' => $kept,
            ];
        }

        return $out;
    }

    /**
     * Commande à envoyer : aucun article indisponible, et assez de stock pour toute la commande (deux plats peuvent
     * prendre le même ingrédient).
     */
    public function assertCanOrder(TableOrder $order): void
    {
        $articles = $sold = $ids = [];
        $cafe = $order->getCafe();
        foreach ($order->getLines() as $line) {
            if (null !== $a = $line->getArticle()) {
                $articles[$a->getId()] = $a;
                $sold[] = [$a->getId(), $line->getSoldQuantity()];
            }
            // Menu : ce sont les articles choisis qui sortent du stock
            foreach ($line->getParts() as $p) {
                $ids[] = $p['articleId'];
                $sold[] = [$p['articleId'], $line->getQuantity()];
            }
        }
        $articles += $this->menus->linked($cafe, $ids);
        $states = $this->of($cafe, array_values($articles));
        foreach ($articles as $id => $article) {
            if ($states[$id]['unavailable']) {
                throw new BusinessRuleException([sprintf('« %s » n\'est plus disponible : retirez-le de la commande.', $article->getName())]);
            }
        }
        if (!$cafe->stockHidesArticles()) {
            return;
        }
        $products = [];
        foreach ($articles as $article) {
            foreach ($article->getRecipe() as $r) {
                $products[$r->getProduct()->getId()] = $r->getProduct();
            }
        }
        $tracked = $this->tracked($products);
        $left = array_map(static fn (Product $p) => $p->getQuantity(), $products);
        foreach ($sold as [$id, $quantity]) {
            $article = $articles[$id] ?? null;
            if (null === $article || $states[$article->getId()]['kept']) {
                continue;
            }
            foreach ($article->getRecipe() as $r) {
                $id = $r->getProduct()->getId();
                if (!isset($tracked[$id]) || $r->getProduct()->getQuantity() < 0) {
                    continue;
                }
                if ($left[$id] < $r->getQuantity() * $quantity) {
                    $possible = $article->isSoldByWeight() ? 0 : intdiv($left[$id], $r->getQuantity());
                    throw new BusinessRuleException([$possible > 0
                        ? sprintf('« %s » : il en reste %d. Baissez la quantité.', $article->getName(), $possible)
                        : sprintf('« %s » : il n\'en reste pas assez pour cette commande. Baissez les quantités.', $article->getName())]);
                }
                $left[$id] -= $r->getQuantity() * $quantity;
            }
        }
    }

    /** Le gérant remet l'article en vente : si le stock dit qu'il en manque, sa décision l'emporte. */
    public function putBack(Article $article): void
    {
        $missing = [] !== $this->of($article->getCafe(), [$article])[$article->getId()]['missing'];
        $article->markAvailable($missing ? (int) $this->em->createQuery('SELECT MAX(m.id) FROM App\Entity\StockMovement m WHERE m.cafe = :cafe')
            ->setParameter('cafe', $article->getCafe())->getSingleScalarResult() : null);
    }

    /** Une pièce, ou la plus petite part d'un article vendu au poids */
    private static function smallestSale(Article $article): int
    {
        return $article->isSoldByWeight() ? WeightPortions::SMALLEST : 1;
    }

    /**
     * Produits dont le stock est tenu : au moins un achat, un comptage ou un stock de départ.
     *
     * @param array<int, Product> $products
     *
     * @return array<int, true>
     */
    private function tracked(array $products): array
    {
        if ([] === $products) {
            return [];
        }

        $moved = $this->em->createQueryBuilder()->select('DISTINCT IDENTITY(m.product)')->from(StockMovement::class, 'm')
            ->where('m.product IN (:products) AND m.type IN (:types) AND m.cancelled = false')
            ->setParameter('products', array_keys($products))
            ->setParameter('types', [MovementType::Purchase, MovementType::Opening, MovementType::Inventory])
            ->getQuery()->getSingleColumnResult();
        // Compté à zéro dès le premier jour : aucun mouvement, mais le stock est bien connu
        $counted = $this->em->createQueryBuilder()->select('DISTINCT IDENTITY(c.product)')->from(StockCount::class, 'c')
            ->where('c.product IN (:products)')->setParameter('products', array_keys($products))
            ->getQuery()->getSingleColumnResult();

        return array_fill_keys(array_map('intval', [...$moved, ...$counted]), true);
    }

    /**
     * Remis en vente par le gérant alors que le stock disait non : vrai jusqu'au prochain achat ou comptage
     * d'un des produits qui manquent. Le stock est alors à jour, il décide de nouveau.
     *
     * @param array<int, Product> $missing
     */
    private function isKept(Article $article, array $missing): bool
    {
        if (null === $since = $article->getStockIgnoredAfter()) {
            return false;
        }

        return 0 === (int) $this->em->createQueryBuilder()->select('COUNT(m.id)')->from(StockMovement::class, 'm')
            ->where('m.product IN (:products) AND m.type IN (:types) AND m.cancelled = false AND m.id > :since')
            ->setParameter('products', array_keys($missing))
            ->setParameter('types', [MovementType::Purchase, MovementType::Opening, MovementType::Inventory])
            ->setParameter('since', $since)
            ->getQuery()->getSingleScalarResult();
    }

    /**
     * Recettes et produits en une seule requête, plutôt qu'une par article.
     *
     * @param list<Article> $articles
     */
    private function loadRecipes(array $articles): void
    {
        if (\count($articles) > 1) {
            $this->em->createQueryBuilder()->select('a', 'r', 'p')->from(Article::class, 'a')
                ->leftJoin('a.recipe', 'r')->leftJoin('r.product', 'p')
                ->where('a IN (:articles)')->setParameter('articles', $articles)
                ->getQuery()->getResult();
        }
    }
}
