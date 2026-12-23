<?php

namespace App\Service\Analytics;

use App\Entity\Article;
use App\Entity\Cafe;
use App\Entity\Product;
use App\Entity\Supplier;
use App\Entity\SupplierMapping;
use App\Enum\Unit;
use App\Exception\BusinessRuleException;
use App\Service\Stock\StockLedger;
use App\Service\Text;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Import du stock et des recettes (tableur .xlsx ou .csv), une ligne par produit, ou par produit et par article :
 * Produit | Unité (pièce, kg, litre, g, ml) | Stock | Prix d'achat (DT par pièce, kg ou litre) | Seuil | Fournisseur | Article vendu |
 * Quantité par vente (pièce, g ou ml).
 * Les produits inconnus sont créés ; le stock est porté à la quantité du fichier (entrée au prix d'achat) ;
 * « Article vendu » relie le produit à un article de la carte : chaque vente de l'article retire cette quantité.
 */
final class StockImport
{
    private const MAX_ROWS = 20_000;

    public function __construct(
        private readonly EntityManagerInterface $em,
        private readonly StockLedger $ledger,
    ) {
    }

    /** @return array{products: int, created: int, recipes: int, articles: int, suppliers: int, value: int, missing: list<string>} */
    public function import(Cafe $cafe, string $path, string $filename): array
    {
        $rows = str_ends_with(strtolower($filename), '.csv') ? SalesHistoryImport::readCsv($path) : SalesHistoryImport::readXlsx($path);
        $header = array_map(static fn ($h) => Text::key((string) $h), array_shift($rows) ?? []);
        $col = static function (array $names) use ($header): ?int {
            foreach ($names as $n) {
                foreach ($header as $i => $h) {
                    if (str_starts_with($h, $n)) {
                        return $i;
                    }
                }
            }

            return null;
        };
        $c = [
            'name' => $col(['produit', 'designation', 'ingredient']), 'unit' => $col(['unite']), 'stock' => $col(['stock', 'quantite en stock']),
            'cost' => $col(['prix', 'cout']), 'min' => $col(['seuil', 'minimum']), 'supplier' => $col(['fournisseur']),
            'article' => $col(['article', 'plat', 'vendu']), 'per' => $col(['quantite par', 'par vente', 'dose']),
        ];
        if (null === $c['name']) {
            throw new BusinessRuleException(['La première ligne doit nommer les colonnes : Produit, Unité, Stock, Prix d\'achat, Seuil, Fournisseur, Article vendu, Quantité par vente.']);
        }
        if (\count($rows) > self::MAX_ROWS) {
            throw new BusinessRuleException([sprintf('Le fichier dépasse %d lignes.', self::MAX_ROWS)]);
        }
        $num = static fn (mixed $v): ?float => null === $v || '' === trim((string) $v) ? null : (float) str_replace([',', ' '], ['.', ''], (string) $v);
        $cell = static fn (array $row, ?int $i): string => null === $i ? '' : trim((string) ($row[$i] ?? ''));

        $products = [];
        foreach ($this->em->getRepository(Product::class)->findBy(['cafe' => $cafe]) as $p) {
            $products[Text::key($p->getName())] = $p;
        }
        $articles = [];
        foreach ($this->em->getRepository(Article::class)->findBy(['cafe' => $cafe]) as $a) {
            $articles[Text::key($a->getName())] = $a;
        }
        $suppliers = [];
        foreach ($this->em->getRepository(Supplier::class)->findBy(['cafe' => $cafe]) as $s) {
            $suppliers[Text::key($s->getName())] = $s;
        }
        $mapped = [];
        foreach ($this->em->getRepository(SupplierMapping::class)->findBy(['supplier' => array_values($suppliers) ?: [0]]) as $m) {
            $mapped[$m->getSupplier()->getId().'|'.$m->getProduct()->getId()] = true;
        }

        $created = $newSuppliers = $recipes = 0;
        $stock = [];
        $linked = [];
        $missing = [];
        $errors = [];
        foreach ($rows as $n => $row) {
            $name = $cell($row, $c['name']);
            if ('' === $name) {
                continue;
            }
            $key = Text::key($name);
            // « kg » et « litre » : stock, seuil et prix sont en kilos ou en litres ; le stock est tenu en grammes ou en ml
            $unitText = Text::key($cell($row, $c['unit']));
            $factor = \in_array($unitText, ['kg', 'kilo', 'kilos', 'kilogramme', 'kilogrammes', 'l', 'litre', 'litres'], true) ? 1000 : 1;
            if (!isset($products[$key])) {
                $unit = match (true) {
                    \in_array($unitText, ['g', 'gr', 'gramme', 'grammes', 'kg', 'kilo', 'kilos', 'kilogramme', 'kilogrammes'], true) => Unit::Gram,
                    \in_array($unitText, ['ml', 'cl', 'l', 'litre', 'litres', 'millilitre', 'millilitres'], true) => Unit::Milliliter,
                    default => Unit::Piece,
                };
                $products[$key] = new Product($cafe, mb_substr($name, 0, 120), $unit);
                $this->em->persist($products[$key]);
                ++$created;
            }
            if (Unit::Piece === $products[$key]->getUnit()) {
                $factor = 1;
            }
            $product = $products[$key];
            if (null !== ($min = $num($row[$c['min']] ?? null)) && null !== $c['min']) {
                $product->setMinThreshold(max(0, (int) round($min * $factor)));
            }
            // Quantité et prix : la première ligne du produit qui les donne
            $qty = null === $c['stock'] ? null : $num($row[$c['stock']] ?? null);
            if (null !== $qty && !isset($stock[$key])) {
                $cost = null === $c['cost'] ? null : $num($row[$c['cost']] ?? null);
                $stock[$key] = [$product, max(0, (int) round($qty * $factor)), null === $cost ? null : $cost / $factor];
            }
            $supplierName = $cell($row, $c['supplier']);
            if ('' !== $supplierName) {
                $sKey = Text::key($supplierName);
                if (!isset($suppliers[$sKey])) {
                    $this->em->persist($suppliers[$sKey] = new Supplier($cafe, mb_substr($supplierName, 0, 120)));
                    ++$newSuppliers;
                }
                $this->em->flush();
                if (!isset($mapped[$suppliers[$sKey]->getId().'|'.$product->getId()])) {
                    $this->em->persist(new SupplierMapping($suppliers[$sKey], $product->getName(), $product, 1.0));
                    $mapped[$suppliers[$sKey]->getId().'|'.$product->getId()] = true;
                }
            }
            $articleName = $cell($row, $c['article']);
            if ('' !== $articleName) {
                $article = $articles[Text::key($articleName)] ?? null;
                if (null === $article) {
                    $missing[$articleName] = true;
                    continue;
                }
                $per = null === $c['per'] ? 1.0 : ($num($row[$c['per']] ?? null) ?? 1.0);
                if ($per < 0) {
                    if (\count($errors) < 5) {
                        $errors[] = sprintf('Ligne %d : quantité par vente négative.', $n + 2);
                    }
                    continue;
                }
                // Le fichier remplace la recette précédente de l'article (appliquée après la lecture)
                $linked[spl_object_id($article)] ??= [$article, []];
                $linked[spl_object_id($article)][1][spl_object_id($product)] = [$product, max(1, (int) round($per))];
                ++$recipes;
            }
        }
        if ([] !== $errors) {
            throw new BusinessRuleException($errors);
        }
        foreach ($linked as [$article, $wanted]) {
            foreach ($article->getRecipe()->toArray() as $line) {
                if (!isset($wanted[spl_object_id($line->getProduct())])) {
                    $article->setIngredient($line->getProduct(), 0);
                }
            }
            foreach ($wanted as [$product, $quantity]) {
                $article->setIngredient($product, $quantity);
            }
        }
        $this->em->flush();

        $today = new \DateTimeImmutable('today');
        $value = 0;
        foreach ($stock as [$product, $qty, $cost]) {
            $gap = $qty - $product->getQuantity();
            if ($gap > 0 && null !== $cost && $cost > 0) {
                $this->ledger->purchase($product, $gap, (int) round($gap * $cost * 1000), $today);
            } else {
                if (null !== $cost && $cost > 0) {
                    $product->setLastCost($cost * 1000);
                }
                $this->ledger->adjustTo($product, $qty, $today, 'Stock importé');
            }
            $value += (int) round($qty * ($product->getAverageCost() ?: $product->getLastCost()));
        }
        $this->em->flush();

        return [
            'products' => \count($stock), 'created' => $created, 'recipes' => $recipes, 'articles' => \count($linked),
            'suppliers' => $newSuppliers, 'value' => $value, 'missing' => \array_slice(array_keys($missing), 0, 20),
        ];
    }
}
