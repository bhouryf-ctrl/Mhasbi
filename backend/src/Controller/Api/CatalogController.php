<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\Article;
use App\Entity\Product;
use App\Entity\Supplier;
use App\Enum\Unit;
use App\Exception\BusinessRuleException;
use App\Repository\ArticleRepository;
use App\Repository\ProductRepository;
use App\Repository\SupplierRepository;
use App\Service\Stock\Availability;
use App\Service\Stock\StockLedger;
use App\Service\Storage\DocumentStorage;
use Symfony\Component\HttpFoundation\File\UploadedFile;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\HttpFoundation\Response;
use Symfony\Component\Routing\Attribute\Route;

/**
 * Paramétrage du café : produits, fournisseurs, articles de caisse et fiches recettes.
 */
#[Route('/api')]
final class CatalogController extends ApiController
{
    #[Route('/products', methods: ['GET'])]
    public function products(ProductRepository $products): JsonResponse
    {
        return $this->json(array_map($this->presenter->product(...), $products->withLots($this->cafe())));
    }

    #[Route('/products', methods: ['POST'])]
    public function createProduct(Request $request): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $unit = Unit::tryFrom((string) $in->requiredString('unit'))
            ?? throw new BusinessRuleException(['Unité attendue : g, ml ou u.']);
        $product = new Product($this->cafe(), $in->requiredString('name', 120), $unit);
        $this->applyProduct($product, $in);
        $this->em->persist($product);
        $this->flushUnique('Un produit porte déjà ce nom.');

        return $this->json($this->presenter->product($product), Response::HTTP_CREATED);
    }

    #[Route('/products/{id}', methods: ['PATCH'], requirements: ['id' => '\d+'])]
    public function updateProduct(int $id, Request $request): JsonResponse
    {
        $product = $this->own(Product::class, $id);
        $in = Payload::fromRequest($request);
        if ($in->has('name')) {
            $product->setName($in->requiredString('name', 120));
        }
        $this->applyProduct($product, $in);
        $this->flushUnique('Un produit porte déjà ce nom.');

        return $this->json($this->presenter->product($product));
    }

    #[Route('/suppliers', methods: ['GET'])]
    public function suppliers(SupplierRepository $suppliers): JsonResponse
    {
        return $this->json(array_map($this->presenter->supplier(...), $suppliers->findBy(['cafe' => $this->cafe()], ['name' => 'ASC'])));
    }

    /**
     * Achats, dette et retard de chaque fournisseur, sur toutes ses factures validées : la liste des factures
     * arrive par pages et ne suffit pas à faire ces totaux.
     */
    #[Route('/suppliers/balances', methods: ['GET'])]
    public function supplierBalances(): JsonResponse
    {
        $out = [];
        $invoices = $this->em->getRepository(\App\Entity\Invoice::class)->findBy(['cafe' => $this->cafe(), 'status' => \App\Enum\DocumentStatus::Validated]);
        foreach ($invoices as $i) {
            if (null === $id = $i->getSupplier()?->getId()) {
                continue;
            }
            $out[$id] ??= ['supplierId' => $id, 'invoices' => 0, 'bought' => 0, 'due' => 0, 'overdue' => 0, 'nextDue' => null, 'last' => null];
            $amount = $i->getAmountToPay();
            ++$out[$id]['invoices'];
            $out[$id]['bought'] += $amount;
            $day = $i->getIssuedOn()?->format('Y-m-d');
            $out[$id]['last'] = max($out[$id]['last'], $day);
            if (null !== $i->getPaidOn()) {
                continue;
            }
            // Payée en partie : seul le reste est dû
            $out[$id]['due'] += $i->getRemaining();
            $out[$id]['overdue'] += $i->isOverdue() ? $i->getRemaining() : 0;
            $due = $i->getDueOn()?->format('Y-m-d');
            $out[$id]['nextDue'] = null === $out[$id]['nextDue'] ? $due : min($out[$id]['nextDue'], $due ?? $out[$id]['nextDue']);
        }

        return $this->json(array_values($out));
    }

    /** Totaux de la page Documents, sur tous les documents et pas seulement ceux déjà affichés. */
    #[Route('/documents/totals', methods: ['GET'])]
    public function documentTotals(): JsonResponse
    {
        $t = ['invoicesToVerify' => 0, 'closuresToVerify' => 0, 'unpaid' => 0, 'unpaidCount' => 0, 'overdue' => 0, 'overdueCount' => 0, 'cashMissing' => 0, 'cashSurplus' => 0, 'gapCount' => 0];
        foreach ($this->em->getRepository(\App\Entity\Invoice::class)->findBy(['cafe' => $this->cafe()]) as $i) {
            $amount = $i->getRemaining();
            $t['invoicesToVerify'] += \App\Enum\DocumentStatus::ToVerify === $i->getStatus() ? 1 : 0;
            if ($i->isValidated() && null === $i->getPaidOn()) {
                $t['unpaid'] += $amount;
                ++$t['unpaidCount'];
            }
            if ($i->isOverdue()) {
                $t['overdue'] += $amount;
                ++$t['overdueCount'];
            }
        }
        foreach ($this->em->getRepository(\App\Entity\CashClosure::class)->findBy(['cafe' => $this->cafe()]) as $c) {
            $t['closuresToVerify'] += \App\Enum\DocumentStatus::ToVerify === $c->getStatus() ? 1 : 0;
            // Ce qui manque un jour n'est pas effacé par un surplus un autre jour
            $gap = $c->getCashGap() ?? 0;
            $t['cashMissing'] += max(0, -$gap);
            $t['cashSurplus'] += max(0, $gap);
            $t['gapCount'] += 0 !== $gap ? 1 : 0;
        }

        return $this->json($t);
    }

    #[Route('/suppliers', methods: ['POST'])]
    public function createSupplier(Request $request): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $supplier = (new Supplier($this->cafe(), $in->requiredString('name', 120)))->setTaxId($in->string('taxId', null, 40))->setPhone(self::phone($in));
        $this->em->persist($supplier);
        $this->flushUnique('Ce fournisseur existe déjà.');

        return $this->json($this->presenter->supplier($supplier), Response::HTTP_CREATED);
    }

    #[Route('/suppliers/{id}', methods: ['PATCH'], requirements: ['id' => '\d+'])]
    public function updateSupplier(int $id, Request $request): JsonResponse
    {
        $supplier = $this->own(Supplier::class, $id);
        $in = Payload::fromRequest($request);
        if ($in->has('name')) {
            $supplier->setName($in->requiredString('name', 120));
        }
        if ($in->has('taxId')) {
            $supplier->setTaxId($in->string('taxId', null, 40));
        }
        if ($in->has('phone')) {
            $supplier->setPhone(self::phone($in));
        }
        $this->flushUnique('Ce fournisseur existe déjà.');

        return $this->json($this->presenter->supplier($supplier));
    }

    /** Téléphone écrit comme on veut (espaces, +216), avec au moins 8 chiffres ; vide : aucun. */
    private static function phone(Payload $in): ?string
    {
        $phone = trim((string) $in->string('phone', null, 30));
        if ('' === $phone) {
            return null;
        }
        if (1 !== preg_match('/^[+]?[0-9 .()\/-]+$/', $phone) || \strlen((string) preg_replace('/\D/', '', $phone)) < 8) {
            throw new BusinessRuleException(['Numéro de téléphone incomplet.']);
        }

        return $phone;
    }

    #[Route('/articles', methods: ['GET'])]
    public function articles(ArticleRepository $articles, Availability $availability): JsonResponse
    {
        $all = $articles->forCafe($this->cafe());
        $states = $availability->of($this->cafe(), $all);

        return $this->json(array_map(fn (Article $a) => $this->presenter->article($a) + ['availability' => $states[$a->getId()]], $all));
    }

    /**
     * Article grisé ou remis en vente : { state: "available" | "today" (revient demain) | "off" (jusqu'à nouvel ordre) }.
     * « available » l'emporte sur le stock jusqu'au prochain achat ou comptage.
     */
    #[Route('/articles/{id}/availability', methods: ['PUT'], requirements: ['id' => '\d+'])]
    public function setAvailability(int $id, Request $request, Availability $availability): JsonResponse
    {
        $article = $this->own(Article::class, $id);
        match ((string) Payload::fromRequest($request)->string('state', '', 10)) {
            'available' => $availability->putBack($article),
            'today' => $article->markSoldOut($this->cafe()->businessDay()),
            'off' => $article->markSoldOut(null),
            default => throw new BusinessRuleException(['Choix inconnu.']),
        };
        $this->em->flush();

        return $this->json($this->presenter->article($article) + ['availability' => $availability->of($this->cafe(), [$article])[$id]]);
    }

    /** Catégories de la carte et leur famille (cuisine, boissons, autres) : choisie par le propriétaire ou reconnue par mots */
    #[Route('/article-categories', methods: ['GET'])]
    public function categoryFamilies(ArticleRepository $articles): JsonResponse
    {
        $chosen = $this->cafe()->getCategoryFamilies();
        $rows = [];
        foreach ($articles->forCafe($this->cafe()) as $article) {
            $name = trim((string) $article->getCategory());
            $key = \App\Service\Text::key($name);
            if ('' === $name || isset($rows[$key])) {
                continue;
            }
            $rows[$key] = ['category' => $name, 'family' => \App\Service\Analytics\SalesTable::family($name, $chosen), 'chosen' => isset($chosen[$key]),
                'guessed' => \App\Service\Analytics\SalesTable::family($name)];
        }
        usort($rows, static fn ($a, $b) => strcasecmp($a['category'], $b['category']));

        return $this->json(['families' => [\App\Service\Analytics\SalesTable::FOOD, \App\Service\Analytics\SalesTable::DRINKS, \App\Service\Analytics\SalesTable::OTHER], 'categories' => array_values($rows)]);
    }

    /** Le propriétaire choisit la famille d'une catégorie : { category, family: Cuisine | Boissons | Autres | null (reconnue par mots) } */
    #[Route('/article-categories/family', methods: ['PUT'])]
    public function setCategoryFamily(Request $request, ArticleRepository $articles): JsonResponse
    {
        $this->denyAccessUnlessGranted('ROLE_OWNER');
        $in = Payload::fromRequest($request);
        $key = \App\Service\Text::key(trim((string) $in->string('category', '', 120)));
        if ('' === $key) {
            throw new BusinessRuleException(['Catégorie manquante.']);
        }
        $family = $in->isNull('family') ? null : (string) $in->string('family', '', 20);
        if (null !== $family && !\in_array($family, [\App\Service\Analytics\SalesTable::FOOD, \App\Service\Analytics\SalesTable::DRINKS, \App\Service\Analytics\SalesTable::OTHER], true)) {
            throw new BusinessRuleException(['Famille inconnue.']);
        }
        $chosen = $this->cafe()->getCategoryFamilies();
        if (null === $family) {
            unset($chosen[$key]);
        } else {
            $chosen[$key] = $family;
        }
        // Au plus 200 catégories gardées : les plus anciennes choisies partent d'abord
        $this->cafe()->setCategoryFamilies(\array_slice($chosen, -200, null, true));
        $this->em->flush();

        return $this->categoryFamilies($articles);
    }

    #[Route('/articles', methods: ['POST'])]
    public function createArticle(Request $request, StockLedger $ledger): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $article = new Article($this->cafe(), $in->requiredString('name', 120));
        $this->applyArticle($article, $in);
        $this->em->persist($article);
        $this->applyStock($article, $in, $ledger);
        $this->flushUnique('Un article porte déjà ce nom.');

        return $this->json($this->presenter->article($article), Response::HTTP_CREATED);
    }

    /** Modifie un article et, si « recipe » est fourni, remplace toute sa fiche recette. */
    #[Route('/articles/{id}', methods: ['PATCH'], requirements: ['id' => '\d+'])]
    public function updateArticle(int $id, Request $request, \App\Service\Accounting\SalesVat $salesVat, StockLedger $ledger): JsonResponse
    {
        $article = $this->own(Article::class, $id);
        $in = Payload::fromRequest($request);
        if ($in->has('name')) {
            $article->setName($in->requiredString('name', 120));
            $this->renameInMenus($article);
        }
        $oldRate = $article->getVatRate();
        $this->applyArticle($article, $in);
        $this->applyStock($article, $in, $ledger);
        $this->flushUnique('Un article porte déjà ce nom.');
        $salesVat->articleRateChanged($this->cafe(), [$id], $oldRate, $article->getVatRate());

        return $this->json($this->presenter->article($article));
    }

    /** Photo d'un article (champ « photo » : JPEG, PNG ou WebP), affichée dans « Ma journée » et sur la carte des tables. */
    #[Route('/articles/{id}/photo', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function uploadArticlePhoto(int $id, Request $request, DocumentStorage $storage): JsonResponse
    {
        $article = $this->own(Article::class, $id);
        $file = $request->files->get('photo');
        if (!$file instanceof UploadedFile || !$file->isValid()) {
            throw new BusinessRuleException(['Ajoutez une photo.']);
        }
        $extension = ['image/jpeg' => 'jpg', 'image/png' => 'png', 'image/webp' => 'webp'][$file->getMimeType()] ?? null;
        if (null === $extension) {
            throw new BusinessRuleException(['Photo JPEG, PNG ou WebP attendue.']);
        }
        if ($file->getSize() > 8 * 1024 * 1024) {
            throw new BusinessRuleException(['Photo trop lourde (8 Mo au plus).']);
        }
        $old = $article->getPhoto();
        $article->setPhoto($storage->store($this->cafe()->getId(), $file->getPathname(), $extension));
        $this->em->flush();
        if (null !== $old) {
            $storage->delete($old);
        }

        return $this->json($this->presenter->article($article));
    }

    #[Route('/articles/{id}/photo', methods: ['GET'], requirements: ['id' => '\d+'])]
    public function articlePhoto(int $id, DocumentStorage $storage): Response
    {
        $key = $this->own(Article::class, $id)->getPhoto() ?? throw $this->createNotFoundException();
        try {
            $content = $storage->read($key);
        } catch (\Throwable) {
            throw $this->createNotFoundException();
        }
        $type = ['png' => 'image/png', 'webp' => 'image/webp'][pathinfo($key, \PATHINFO_EXTENSION)] ?? 'image/jpeg';

        return new Response($content, 200, ['Content-Type' => $type, 'Cache-Control' => 'private, max-age=86400']);
    }

    #[Route('/articles/{id}/photo', methods: ['DELETE'], requirements: ['id' => '\d+'])]
    public function deleteArticlePhoto(int $id, DocumentStorage $storage): JsonResponse
    {
        $article = $this->own(Article::class, $id);
        if (null !== $key = $article->getPhoto()) {
            $article->setPhoto(null);
            $this->em->flush();
            $storage->delete($key);
        }

        return $this->json($this->presenter->article($article));
    }

    private function applyProduct(Product $product, Payload $in): void
    {
        if ($in->has('minThreshold')) {
            $product->setMinThreshold((int) $in->positiveInt('minThreshold'));
        }
        if ($in->has('supplierId')) {
            $supplierId = $in->int('supplierId');
            $product->setSupplier(null === $supplierId ? null : $this->own(Supplier::class, $supplierId));
        }
        if ($in->has('containerSize')) {
            $product->setContainerSize($in->positiveInt('containerSize'));
        }
        if ($in->has('shiftCheck')) {
            $product->setShiftCheck($in->bool('shiftCheck', false));
        }
    }

    /** @return array<int, Article> articles qu'un menu peut proposer */
    private function linkable(Article $menu): array
    {
        $out = [];
        foreach ($this->em->getRepository(Article::class)->findBy(['cafe' => $this->cafe()]) as $a) {
            if ($a !== $menu) {
                $out[(int) $a->getId()] = $a;
            }
        }

        return $out;
    }

    /** Un article renommé garde son nom à jour dans les menus qui le proposent. */
    private function renameInMenus(Article $article): void
    {
        foreach ($this->linkable($article) as $menu) {
            if (!\in_array($article->getId(), \App\Service\Menu\MenuParts::ids($menu), true)) {
                continue;
            }
            $options = $menu->getOptions();
            foreach ($options as &$group) {
                foreach ($group['choices'] as &$choice) {
                    if (($choice['articleId'] ?? null) === $article->getId()) {
                        $choice['name'] = $article->getName();
                    }
                }
                unset($choice);
            }
            unset($group);
            $menu->setOptions($options);
        }
    }

    private function applyArticle(Article $article, Payload $in): void
    {
        if ($in->has('description')) {
            $article->setDescription($in->string('description'));
        }
        if ($in->has('category')) {
            $article->setCategory($in->string('category', null, 60) ?: null);
        }
        if ($in->has('salePrice')) {
            $article->setSalePrice((int) $in->positiveInt('salePrice'));
        }
        if ($in->has('vatRate')) {
            $rate = (int) $in->positiveInt('vatRate');
            // Taux légaux tunisiens seulement (évite une faute de frappe comme 91 %)
            if (!\in_array($rate, [0, 7, 13, 19], true)) {
                throw new BusinessRuleException(['Le taux de TVA doit être 0, 7, 13 ou 19 %.']);
            }
            $article->setVatRate($rate);
        }
        if ($in->has('soldByWeight')) {
            $article->setSoldByWeight((bool) $in->bool('soldByWeight'));
        }
        if ($in->has('options')) {
            $article->setOptions(\App\Service\Menu\ArticleOptions::read($in->list('options'), $this->linkable($article)));
        }
        // Un article proposé dans un menu ne devient ni un menu, ni un article au poids
        if ($article->isSoldByWeight() || [] !== \App\Service\Menu\MenuParts::ids($article)) {
            foreach (null === $article->getId() ? [] : $this->linkable($article) as $menu) {
                if (\in_array($article->getId(), \App\Service\Menu\MenuParts::ids($menu), true)) {
                    throw new \App\Exception\BusinessRuleException([sprintf('« %s » est proposé dans « %s » : retirez-le d\'abord de ce menu.', $article->getName(), $menu->getName())]);
                }
            }
        }
        if ($in->has('shortName')) {
            $article->setShortName($in->isNull('shortName') ? null : $in->string('shortName', null, 24));
        }
        if ($in->has('station')) {
            $station = $in->isNull('station') ? null : $in->string('station', null, 8);
            if (null !== $station && !\in_array($station, \App\Service\Menu\ArticleOptions::STATIONS, true)) {
                throw new BusinessRuleException(['Lieu de préparation inconnu.']);
            }
            $article->setStation($station);
        }
        if ($in->has('visibleOnMenu')) {
            $article->setVisibleOnMenu((bool) $in->bool('visibleOnMenu'));
        }
        if ($in->has('position')) {
            $article->setPosition((int) $in->positiveInt('position'));
        }
        if ($in->has('recipe')) {
            $wanted = [];
            foreach ($in->list('recipe') as $line) {
                $product = $this->own(Product::class, $line->int('productId'));
                $quantity = (int) $line->positiveInt('quantity');
                if ($quantity <= 0) {
                    throw new BusinessRuleException([sprintf('« %s » : la quantité doit être positive.', $product->getName())]);
                }
                $wanted[spl_object_id($product)] = [$product, $quantity];
            }
            foreach ($article->getRecipe()->toArray() as $existing) {
                if (!isset($wanted[spl_object_id($existing->getProduct())])) {
                    $article->setIngredient($existing->getProduct(), 0);
                }
            }
            foreach ($wanted as [$product, $quantity]) {
                $article->setIngredient($product, $quantity);
            }
        }
    }

    /**
     * Commerce qui revend sans transformer : { stock: { quantity?, unitCost? } } relie l'article à un produit du stock
     * du même nom (créé s'il n'existe pas), et chaque vente en retire un. { stock: null } arrête le suivi.
     * quantity : ce qu'il y a en rayon aujourd'hui ; unitCost : prix d'achat en millimes (au kilo si vendu au poids).
     */
    private function applyStock(Article $article, Payload $in, StockLedger $ledger): void
    {
        if (!$in->has('stock')) {
            return;
        }
        if ($in->isNull('stock')) {
            foreach ($article->getRecipe()->toArray() as $line) {
                $article->setIngredient($line->getProduct(), 0);
            }

            return;
        }
        $stock = Payload::fromArray($in->map('stock'));
        $unit = $article->isSoldByWeight() ? Unit::Gram : Unit::Piece;
        $current = 1 === $article->getRecipe()->count() ? $article->getRecipe()->first()->getProduct() : null;
        $product = $current ?? $this->em->getRepository(Product::class)->findOneBy(['cafe' => $this->cafe(), 'name' => $article->getName()]);
        if (null !== $product && $product->getUnit() !== $unit) {
            throw new BusinessRuleException([sprintf('Le produit « %s » du stock se compte en %s : changez le nom de l\'article, ou la vente au poids.', $product->getName(), $product->getUnit()->label())]);
        }
        $new = null === $product;
        if ($new) {
            $product = new Product($this->cafe(), $article->getName(), $unit);
            $this->em->persist($product);
        }
        if ([] === $article->getRecipe()->toArray()) {
            $article->setIngredient($product, 1);
        }
        $quantity = $stock->positiveInt('quantity');
        if (null === $quantity || 0 === $quantity) {
            return;
        }
        // Stock de départ seulement : ensuite, ce sont les factures et les inventaires qui le changent
        if (!$new && [] !== $this->em->getRepository(\App\Entity\StockMovement::class)->findBy(['product' => $product], null, 1)) {
            throw new BusinessRuleException([sprintf('« %s » a déjà un stock : corrigez-le avec un inventaire.', $product->getName())]);
        }
        $cost = (int) $stock->positiveInt('unitCost', 0);
        $product->setLastCost(Unit::Gram === $unit ? $cost / 1000 : (float) $cost);
        $this->flushUnique('Un article ou un produit porte déjà ce nom.');
        $ledger->adjustTo($product, $quantity, new \DateTimeImmutable('today'), 'Stock de départ');
    }

    private function flushUnique(string $message): void
    {
        try {
            $this->em->flush();
        } catch (\Doctrine\DBAL\Exception\UniqueConstraintViolationException) {
            throw new BusinessRuleException([$message]);
        }
    }
}
