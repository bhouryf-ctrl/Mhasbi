<?php

namespace App\Service\Menu;

use App\Entity\Article;
use App\Exception\BusinessRuleException;
use App\Service\Register\RegisterSales;

/**
 * Article vendu au poids commandé à table : son prix est au kilo, il se commande donc avec un poids.
 * Le client choisit une part sur la carte (un groupe de choix obligatoire) ; le serveur écrit les grammes pesés.
 */
final class WeightPortions
{
    public const GROUP = 'Poids';

    public const SMALLEST = 100;

    /** Parts proposées au client, en grammes */
    private const PORTIONS = [self::SMALLEST, 250, 500, 1000];

    public static function price(Article $article, int $grams, ?\DateTimeImmutable $at = null): int
    {
        return (int) round(TimedPrices::price($article, $at) * $grams / 1000);
    }

    /**
     * Choix montrés au client : les parts et leur prix, puis les options de l'article.
     *
     * @param list<array{name: string, multiple: bool, required: bool, choices: list<array{name: string, price: int}>}>|null $offered choix encore disponibles (Availability::offered)
     *
     * @return list<array{name: string, multiple: bool, required: bool, choices: list<array{name: string, price: int}>}>
     */
    public static function options(Article $article, ?array $offered = null): array
    {
        if (!$article->isSoldByWeight()) {
            return $offered ?? $article->getOptions();
        }

        return [['name' => self::GROUP, 'multiple' => false, 'required' => true, 'choices' => array_map(
            static fn (int $g) => ['name' => RegisterSales::weight($g), 'price' => self::price($article, $g)], self::PORTIONS,
        )], ...$article->getOptions()];
    }

    /**
     * Poids commandé, retiré des choix pour ne laisser que les options de l'article ; null pour un article à la pièce.
     *
     * @param array{grams?: ?int, options?: list<array{group: string, choice: string}>} $line
     */
    public static function take(Article $article, array &$line): ?int
    {
        $grams = $line['grams'] ?? null;
        if (!$article->isSoldByWeight()) {
            if (null !== $grams) {
                throw new BusinessRuleException([sprintf('« %s » ne se vend pas au poids.', $article->getName())]);
            }

            return null;
        }
        $options = [];
        foreach ($line['options'] ?? [] as $o) {
            if (self::GROUP !== $o['group']) {
                $options[] = $o;
                continue;
            }
            foreach (self::PORTIONS as $g) {
                $grams = RegisterSales::weight($g) === $o['choice'] ? $g : $grams;
            }
        }
        $line['options'] = $options;
        if (null === $grams) {
            throw new BusinessRuleException([sprintf('« %s » se vend au poids : choisissez le poids.', $article->getName())]);
        }
        if ($grams <= 0 || $grams > RegisterSales::MAX_GRAMS) {
            throw new BusinessRuleException([sprintf('Poids attendu : de 1 g à %d kg.', RegisterSales::MAX_GRAMS / 1000)]);
        }

        return $grams;
    }
}
