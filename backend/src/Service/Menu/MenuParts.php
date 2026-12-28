<?php

namespace App\Service\Menu;

use App\Entity\Article;
use App\Entity\Cafe;
use App\Exception\BusinessRuleException;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Menu à prix fixe : un article dont les choix sont d'autres articles de la carte (entrée, plat, dessert).
 * Le client voit une ligne et un prix ; ici, ce prix est réparti entre les articles choisis, selon leur prix à la carte :
 * chacun sort du stock, part à son poste et compte dans les ventes avec sa TVA.
 *
 * Part : { articleId, label, station, vatRate, amount (millimes pour un menu) }.
 *
 * @phpstan-type Part array{articleId: int, label: string, station: string, vatRate: int, amount: int}
 */
final class MenuParts
{
    public function __construct(private readonly EntityManagerInterface $em)
    {
    }

    /**
     * @param list<array{group: string, choice: string, price: int, articleId?: int}> $options choix vérifiés (ArticleOptions::resolve)
     *
     * @return list<Part> vide : ce n'est pas un menu
     */
    public function split(Cafe $cafe, array $options, int $unitPrice): array
    {
        $ids = array_column($options, 'articleId');
        $articles = $this->linked($cafe, $ids);
        // Le prix des choix du menu, pour partager : un article offert dans le menu ne pèse rien, sauf si tous le sont
        $weights = [];
        foreach ($ids as $id) {
            $article = $articles[$id] ?? throw new BusinessRuleException(['Un article de ce menu n\'est plus à la carte : rechargez la carte.']);
            $weights[] = max(0, $article->getSalePrice());
        }
        $whole = array_sum($weights);
        if (0 === $whole) {
            $weights = array_fill(0, \count($ids), 1);
            $whole = \count($ids);
        }
        $parts = [];
        $given = $seen = 0;
        foreach ($ids as $i => $id) {
            // Sommes cumulées arrondies : les parts font toujours le prix exact du menu
            $seen += $weights[$i];
            $upTo = (int) round($unitPrice * $seen / max(1, $whole));
            $parts[] = ['articleId' => $id, 'label' => $articles[$id]->getName(), 'station' => ArticleOptions::station($articles[$id]), 'vatRate' => $articles[$id]->getVatRate(), 'amount' => $upTo - $given];
            $given = $upTo;
        }

        return $parts;
    }

    /**
     * @param list<int> $ids
     *
     * @return array<int, Article>
     */
    public function linked(Cafe $cafe, array $ids): array
    {
        $out = [];
        foreach ([] === $ids ? [] : $this->em->getRepository(Article::class)->findBy(['cafe' => $cafe, 'id' => array_values(array_unique($ids))]) as $a) {
            $out[(int) $a->getId()] = $a;
        }

        return $out;
    }

    /** @return list<int> articles proposés dans ce menu */
    public static function ids(Article $article): array
    {
        $ids = [];
        foreach ($article->getOptions() as $group) {
            $ids = [...$ids, ...array_column($group['choices'], 'articleId')];
        }

        return array_values(array_unique($ids));
    }

    /**
     * Montant par taux de TVA d'une ligne ; la remise se partage comme le prix.
     *
     * @param list<Part> $parts
     *
     * @return array<int, int>
     */
    public static function vat(array $parts, int $rate, int $amount, int $quantity): array
    {
        $whole = array_sum(array_column($parts, 'amount')) * $quantity;
        if ([] === $parts || 0 === $whole) {
            return [$rate => $amount];
        }
        $out = [];
        $given = $seen = 0;
        foreach ($parts as $p) {
            $seen += $p['amount'] * $quantity;
            $upTo = (int) round($amount * $seen / $whole);
            $out[$p['vatRate']] = ($out[$p['vatRate']] ?? 0) + $upTo - $given;
            $given = $upTo;
        }

        return $out;
    }
}
