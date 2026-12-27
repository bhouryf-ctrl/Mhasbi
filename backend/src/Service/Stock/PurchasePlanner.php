<?php

namespace App\Service\Stock;

use App\Entity\Article;
use App\Entity\Cafe;
use App\Entity\InvoiceLine;
use App\Entity\Product;
use App\Enum\DocumentStatus;
use App\Repository\ProductRepository;
use App\Service\Analytics\DemandForecast;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Achats à prévoir : ce que les ventes prévues vont consommer (par les recettes), et les hausses de prix
 * des fournisseurs avec les articles de la carte qu'elles touchent.
 */
final class PurchasePlanner
{
    /** Hausse signalée à partir de 5 % */
    public const PRICE_RISE_PERCENT = 5.0;
    /** Une hausse est signalée pendant 45 jours après la facture */
    private const PRICE_RISE_DAYS = 45;

    public function __construct(
        private readonly EntityManagerInterface $em,
        private readonly ProductRepository $products,
        private readonly DemandForecast $forecast,
        private readonly PurchaseOrders $orders,
    ) {
    }

    /**
     * Bon de commande proposé, regroupé par dernier fournisseur : de quoi tenir $days jours de ventes prévues et
     * garder le seuil en réserve. Un produit sous son seuil sans vente prévue remonte au double du seuil.
     * « toOrder » marque la liste à commander, la même que dans Stock ; les autres lignes sont seulement à prévoir
     * pour ces jours de ventes. Ce qui est déjà commandé n'est pas proposé une deuxième fois.
     *
     * @return list<array<string, mixed>>
     */
    public function order(Cafe $cafe, int $days): array
    {
        $needs = $days > 0 ? $this->needs($cafe, $days) : [];
        $ordered = $this->orders->ordered($cafe);
        $wanted = [];
        foreach ($this->products->forCafe($cafe) as $product) {
            if (isset($ordered[$product->getId()])) {
                continue;
            }
            $daily = $needs[$product->getId()] ?? [];
            $need = (int) ceil(array_sum($daily));
            $below = $product->isBelowThreshold();
            // Le stock peut être passé sous zéro (facture pas encore saisie) : la quantité manquante est rachetée
            $missing = $need > 0
                ? $need + $product->getMinThreshold() - $product->getQuantity()
                : ($below ? max(2 * $product->getMinThreshold() - $product->getQuantity(), 1) : 0);
            if ($missing > 0) {
                $wanted[] = [$product, $missing, $need, $below, self::daysLeft($product->getQuantity(), $daily)];
            }
        }
        $lastLines = $this->lastPurchases($cafe, array_map(static fn (array $w) => $w[0]->getId(), $wanted));
        $groups = [];
        foreach ($wanted as [$product, $missing, $need, $below, $daysLeft]) {
            $last = $lastLines[$product->getId()][0] ?? null;
            $conversion = $last?->getConversion();
            $supplier = $product->getSupplier() ?? $last?->getInvoice()->getSupplier();
            $key = $supplier?->getId() ?? 0;
            $groups[$key] ??= ['supplier' => null === $supplier ? null : ['id' => $supplier->getId(), 'name' => $supplier->getName(), 'phone' => $supplier->getPhone()], 'lines' => []];
            $groups[$key]['lines'][] = [
                'productId' => $product->getId(),
                'product' => $product->getName(),
                'unit' => $product->getUnit()->value,
                'inStock' => $product->getQuantity(),
                'minThreshold' => $product->getMinThreshold(),
                // Ce que le fournisseur écrit sur sa facture, et combien d'unités de base cela fait
                'designation' => $last?->getDesignation(),
                'conversion' => $conversion,
                'unitPrice' => $last?->getUnitPrice(),
                'suggested' => null !== $conversion && $conversion > 0 ? (int) ceil($missing / $conversion) : $missing,
                // Ventes prévues : besoin sur la période (unité de base) et jours tenus avec le stock actuel
                'need' => $need,
                'belowThreshold' => $below,
                'toOrder' => PurchaseOrders::isToOrder($product, $ordered),
                'daysLeft' => $daysLeft,
            ];
        }
        // Le plus urgent d'abord ; les produits sans fournisseur connu en dernier
        foreach ($groups as &$g) {
            usort($g['lines'], static fn ($a, $b) => [$a['daysLeft'] ?? 99, $a['product']] <=> [$b['daysLeft'] ?? 99, $b['product']]);
        }
        unset($g);
        uksort($groups, static fn ($a, $b) => [0 === $a, $a] <=> [0 === $b, $b]);

        return array_values($groups);
    }

    /**
     * Ce que les ventes attendues demandent au stock : le seuil prévu (consommation de la période et réserve minimum),
     * le jour où le produit manque et la quantité à racheter. Les produits qui manquent le plus tôt d'abord.
     *
     * @return list<array<string, mixed>>
     */
    public function coverage(Cafe $cafe, int $days): array
    {
        $needs = $this->needs($cafe, $days);
        $ordered = $this->orders->ordered($cafe);
        $today = $cafe->businessDay();
        $out = [];
        foreach ($this->products->forCafe($cafe) as $product) {
            $daily = $needs[$product->getId()] ?? [];
            $need = (int) ceil(array_sum($daily));
            if ($need <= 0) {
                continue;
            }
            $threshold = $need + $product->getMinThreshold();
            $coming = $ordered[$product->getId()] ?? 0;
            $left = self::daysLeft($product->getQuantity(), $daily);
            $out[] = [
                'productId' => $product->getId(),
                'product' => $product->getName(),
                'unit' => $product->getUnit()->value,
                'inStock' => $product->getQuantity(),
                'ordered' => $coming,
                'need' => $need,
                'minThreshold' => $product->getMinThreshold(),
                'forecastThreshold' => $threshold,
                'missing' => max(0, $threshold - $product->getQuantity() - $coming),
                'runsOut' => null === $left ? null : $today->modify("+$left days")->format('Y-m-d'),
            ];
        }
        usort($out, static fn ($a, $b) => [0 === $a['missing'], $a['runsOut'] ?? '9999', $a['product']] <=> [0 === $b['missing'], $b['runsOut'] ?? '9999', $b['product']]);

        return $out;
    }

    /**
     * Consommation prévue par produit : le reste d'aujourd'hui, puis les $days jours suivants.
     *
     * @return array<int, list<float>> produit => besoin de chaque jour
     */
    public function needs(Cafe $cafe, int $days): array
    {
        $today = $cafe->businessDay();
        $byDay = $this->forecast->quantities($cafe, $today, $today->modify("+$days days"), $today);
        if ([] === array_filter($byDay)) {
            return [];
        }
        // Déjà vendu aujourd'hui : ces produits sont déjà sortis du stock
        $sold = [];
        foreach ($this->em->getConnection()->fetchAllAssociative(
            'SELECT l.article_id AS article, SUM(l.quantity) AS quantity FROM sale_line l JOIN cash_closure c ON c.id = l.closure_id
              WHERE c.cafe_id = :cafe AND c.business_date = :day AND c.status = :validated AND l.article_id IS NOT NULL GROUP BY l.article_id',
            ['cafe' => $cafe->getId(), 'day' => $today->format('Y-m-d'), 'validated' => DocumentStatus::Validated->value],
        ) as $r) {
            $sold[(int) $r['article']] = (int) $r['quantity'];
        }
        $recipes = [];
        foreach ($this->em->createQueryBuilder()->select('a', 'r')->from(Article::class, 'a')->join('a.recipe', 'r')
            ->where('a.cafe = :cafe')->setParameter('cafe', $cafe)->getQuery()->getResult() as $article) {
            foreach ($article->getRecipe() as $line) {
                $recipes[$article->getId()][] = [$line->getProduct()->getId(), $line->getQuantity()];
            }
        }
        $needs = [];
        $i = 0;
        foreach ($byDay as $articles) {
            foreach ($articles as $id => $quantity) {
                $quantity = 0 === $i ? max(0, $quantity - ($sold[$id] ?? 0)) : $quantity;
                foreach ($recipes[$id] ?? [] as [$product, $each]) {
                    $needs[$product] ??= array_fill(0, $days + 1, 0.0);
                    $needs[$product][$i] += $quantity * $each;
                }
            }
            ++$i;
        }

        return $needs;
    }

    /**
     * Hausses de prix : le dernier prix payé, comparé à l'achat d'avant au même fournisseur, ramené à l'unité.
     *
     * @return list<array<string, mixed>> les plus fortes d'abord
     */
    public function priceRises(Cafe $cafe): array
    {
        $since = (new \DateTimeImmutable('today'))->modify('-'.self::PRICE_RISE_DAYS.' days');
        $rises = [];
        foreach ($this->lastPurchases($cafe, null, 12) as $lines) {
            $last = $lines[0];
            $product = $last->getProduct();
            $issued = $last->getInvoice()->getIssuedOn();
            $supplier = $last->getInvoice()->getSupplier();
            $price = self::baseCost($last);
            if (null === $product || null === $issued || $issued < $since || null === $price) {
                continue;
            }
            // Achat d'avant : autre facture du même fournisseur (un prix moins cher ailleurs n'est pas une hausse)
            $before = null;
            foreach (\array_slice($lines, 1) as $l) {
                if ($l->getInvoice() !== $last->getInvoice() && $l->getInvoice()->getSupplier() === $supplier && null !== self::baseCost($l)) {
                    $before = $l;
                    break;
                }
            }
            if (null === $before) {
                continue;
            }
            $old = self::baseCost($before);
            $percent = ($price - $old) / $old * 100;
            if ($percent < self::PRICE_RISE_PERCENT) {
                continue;
            }
            $rises[] = [
                'productId' => $product->getId(),
                'product' => $product->getName(),
                'supplier' => $supplier?->getName(),
                'date' => $issued->format('Y-m-d'),
                'previousDate' => $before->getInvoice()->getIssuedOn()?->format('Y-m-d'),
                'percent' => round($percent, 1),
                // Prix de l'unité du fournisseur (carton, paquet…), au conditionnement de la dernière facture
                'designation' => $last->getDesignation(),
                'price' => (int) round($price * (float) $last->getConversion()),
                'previousPrice' => (int) round($old * (float) $last->getConversion()),
                'articles' => $this->affected($product, $price - $old),
            ];
        }
        usort($rises, static fn ($a, $b) => $b['percent'] <=> $a['percent']);

        return $rises;
    }

    /** @return list<array{articleId: ?int, article: string, extraCost: int, salePrice: int}> articles touchés, le plus gros surcoût d'abord */
    private function affected(Product $product, float $rise): array
    {
        $out = [];
        foreach ($this->em->createQueryBuilder()->select('r', 'a')->from(\App\Entity\RecipeLine::class, 'r')->join('r.article', 'a')
            ->where('r.product = :product')->setParameter('product', $product)->getQuery()->getResult() as $line) {
            $out[] = [
                'articleId' => $line->getArticle()->getId(),
                'article' => $line->getArticle()->getName(),
                'extraCost' => (int) round($line->getQuantity() * $rise),
                'salePrice' => $line->getArticle()->getSalePrice(),
            ];
        }
        usort($out, static fn ($a, $b) => $b['extraCost'] <=> $a['extraCost'] ?: strcmp($a['article'], $b['article']));

        return $out;
    }

    /** Prix payé pour une unité de base (gramme, millilitre, pièce), remise comprise ; null si inconnu ou offert. */
    private static function baseCost(InvoiceLine $line): ?float
    {
        $base = $line->getBaseQuantity();

        return null === $base || $base <= 0 || $line->getTotal() <= 0 ? null : $line->getTotal() / $base;
    }

    /**
     * Derniers achats validés par produit, du plus récent au plus ancien.
     *
     * @param list<int>|null $ids
     *
     * @return array<int, non-empty-list<InvoiceLine>>
     */
    private function lastPurchases(Cafe $cafe, ?array $ids, int $max = 1): array
    {
        if ([] === $ids) {
            return [];
        }
        $rows = $this->em->getConnection()->fetchFirstColumn(
            'SELECT id FROM (
                SELECT l.id, ROW_NUMBER() OVER (PARTITION BY l.product_id ORDER BY i.issued_on DESC NULLS LAST, l.id DESC) AS rank
                  FROM invoice_line l JOIN invoice i ON i.id = l.invoice_id
                 WHERE i.cafe_id = :cafe AND i.status = :validated AND l.product_id IS NOT NULL
             ) x WHERE x.rank <= :max',
            ['cafe' => $cafe->getId(), 'validated' => DocumentStatus::Validated->value, 'max' => $max],
        );
        if ([] === $rows) {
            return [];
        }
        $lines = $this->em->createQueryBuilder()->select('l', 'i', 'p')->from(InvoiceLine::class, 'l')
            ->join('l.invoice', 'i')->join('l.product', 'p')
            ->where('l.id IN (:ids)')->setParameter('ids', $rows)
            ->orderBy('i.issuedOn', 'DESC')->addOrderBy('l.id', 'DESC')->getQuery()->getResult();
        $out = [];
        foreach ($lines as $l) {
            $id = $l->getProduct()->getId();
            if (null === $ids || \in_array($id, $ids, true)) {
                $out[$id][] = $l;
            }
        }

        return $out;
    }

    /** @param list<float> $daily */
    private static function daysLeft(int $stock, array $daily): ?int
    {
        if (array_sum($daily) <= 0) {
            return null;
        }
        $left = $stock;
        foreach ($daily as $i => $need) {
            $left -= $need;
            if ($left < 0) {
                return $i;
            }
        }

        // Tient toute la période
        return null;
    }
}
