<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\Article;
use App\Service\Menu\TimedPrices;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\Routing\Attribute\Route;

/** Prix selon l'heure et le jour (gérant et propriétaire) : happy hour, tarif du soir, week-end. */
#[Route('/api/price-rules')]
final class PriceRuleController extends ApiController
{
    #[Route('', methods: ['GET'])]
    public function index(): JsonResponse
    {
        $articles = array_values(array_filter($this->articles(), static fn (Article $a) => $a->getSalePrice() > 0));

        return $this->json([
            'rules' => $this->cafe()->getPriceRules(),
            'articles' => array_map(static fn (Article $a) => ['id' => $a->getId(), 'name' => $a->getName(), 'category' => $a->getCategory(), 'salePrice' => $a->getSalePrice()], $articles),
        ]);
    }

    /** Toutes les règles à la fois : { rules: [{ id?, name, days, from, to, percent, categories, articles }] } ; la première qui convient l'emporte. */
    #[Route('', methods: ['PUT'])]
    public function save(Request $request): JsonResponse
    {
        $this->cafe()->setPriceRules(TimedPrices::read(Payload::fromRequest($request)->list('rules'), $this->articles()));
        $this->em->flush();

        return $this->index();
    }

    /** @return list<Article> */
    private function articles(): array
    {
        return $this->em->getRepository(Article::class)->findBy(['cafe' => $this->cafe()], ['name' => 'ASC']);
    }
}
