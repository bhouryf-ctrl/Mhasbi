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
        return $this->json(array_map($this->presenter->product(...), $products->forCafe($this->cafe())));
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

    #[Route('/suppliers', methods: ['POST'])]
    public function createSupplier(Request $request): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $supplier = (new Supplier($this->cafe(), $in->requiredString('name', 120)))->setTaxId($in->string('taxId', null, 40));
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
        $this->flushUnique('Ce fournisseur existe déjà.');

        return $this->json($this->presenter->supplier($supplier));
    }

    #[Route('/articles', methods: ['GET'])]
    public function articles(ArticleRepository $articles): JsonResponse
    {
        return $this->json(array_map($this->presenter->article(...), $articles->forCafe($this->cafe())));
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
            throw new BusinessRuleException(['Famille attendue : Cuisine, Boissons ou Autres.']);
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
    public function createArticle(Request $request): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $article = new Article($this->cafe(), $in->requiredString('name', 120));
        $this->applyArticle($article, $in);
        $this->em->persist($article);
        $this->flushUnique('Un article porte déjà ce nom.');

        return $this->json($this->presenter->article($article), Response::HTTP_CREATED);
    }

    /** Modifie un article et, si « recipe » est fourni, remplace toute sa fiche recette. */
    #[Route('/articles/{id}', methods: ['PATCH'], requirements: ['id' => '\d+'])]
    public function updateArticle(int $id, Request $request, \App\Service\Accounting\SalesVat $salesVat): JsonResponse
    {
        $article = $this->own(Article::class, $id);
        $in = Payload::fromRequest($request);
        if ($in->has('name')) {
            $article->setName($in->requiredString('name', 120));
        }
        $oldRate = $article->getVatRate();
        $this->applyArticle($article, $in);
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
        if ($in->has('containerSize')) {
            $product->setContainerSize($in->positiveInt('containerSize'));
        }
        if ($in->has('shiftCheck')) {
            $product->setShiftCheck($in->bool('shiftCheck', false));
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
            $article->setOptions(\App\Service\Menu\ArticleOptions::read($in->list('options')));
        }
        if ($in->has('station')) {
            $station = $in->isNull('station') ? null : $in->string('station', null, 8);
            if (null !== $station && !\in_array($station, \App\Service\Menu\ArticleOptions::STATIONS, true)) {
                throw new BusinessRuleException(['Préparation attendue : cuisine, bar ou rien à préparer.']);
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

    private function flushUnique(string $message): void
    {
        try {
            $this->em->flush();
        } catch (\Doctrine\DBAL\Exception\UniqueConstraintViolationException) {
            throw new BusinessRuleException([$message]);
        }
    }
}
