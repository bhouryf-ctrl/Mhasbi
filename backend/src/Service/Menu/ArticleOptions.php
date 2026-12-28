<?php

namespace App\Service\Menu;

use App\Api\Payload;
use App\Entity\Article;
use App\Exception\BusinessRuleException;
use App\Service\Analytics\SalesTable;

/**
 * Options d'un article (cuisson, sucre, suppléments) : réglage dans la carte, puis choix faits à la commande.
 * Le prix d'un supplément vient toujours de la carte, jamais de la requête.
 *
 * Groupe : { name, multiple (plusieurs choix possibles), required (un choix obligatoire), choices: [{ name, price, articleId? }] }
 * articleId : le choix est un article de la carte (menu à prix fixe, voir MenuParts) ; son nom suit celui de l'article.
 */
final class ArticleOptions
{
    public const KITCHEN = 'kitchen';
    public const BAR = 'bar';
    /** Rien à préparer : l'article n'est envoyé nulle part (bouteille d'eau prise au comptoir) */
    public const NONE = 'none';
    public const STATIONS = [self::KITCHEN, self::BAR, self::NONE];

    private const MAX_GROUPS = 8;
    private const MAX_CHOICES = 20;

    /**
     * Réglage envoyé par l'application, contrôlé.
     *
     * @param list<Payload>       $groups
     * @param array<int, Article> $articles articles de la carte qu'un menu peut proposer
     *
     * @return list<array{name: string, multiple: bool, required: bool, choices: list<array{name: string, price: int, articleId?: int}>}>
     */
    public static function read(array $groups, array $articles = []): array
    {
        if (\count($groups) > self::MAX_GROUPS) {
            throw new BusinessRuleException([sprintf('%d groupes d\'options au plus par article.', self::MAX_GROUPS)]);
        }
        $out = $names = [];
        foreach ($groups as $g) {
            $name = trim($g->requiredString('name', 40));
            $choices = [];
            foreach ($g->list('choices') as $c) {
                $id = $c->int('articleId');
                $linked = null === $id ? null : $articles[$id] ?? null;
                if (null !== $id && (null === $linked || $linked->isSoldByWeight() || [] !== MenuParts::ids($linked))) {
                    throw new BusinessRuleException([sprintf('« %s » : cet article ne peut pas être dans un menu (vendu au poids, menu, ou plus à la carte).', $linked?->getName() ?? $name)]);
                }
                $choice = $linked?->getName() ?? trim($c->requiredString('name', 40));
                if (isset($choices[mb_strtolower($choice)])) {
                    throw new BusinessRuleException([sprintf('Le choix « %s » est en double dans « %s ».', $choice, $name)]);
                }
                $choices[mb_strtolower($choice)] = ['name' => $choice, 'price' => (int) $c->positiveInt('price', 0)] + (null === $id ? [] : ['articleId' => $id]);
            }
            if ([] === $choices || \count($choices) > self::MAX_CHOICES) {
                throw new BusinessRuleException([sprintf('« %s » : ajoutez de 1 à %d choix.', $name, self::MAX_CHOICES)]);
            }
            if (isset($names[mb_strtolower($name)])) {
                throw new BusinessRuleException([sprintf('Le groupe « %s » est en double.', $name)]);
            }
            $names[mb_strtolower($name)] = true;
            $out[] = ['name' => $name, 'multiple' => (bool) $g->bool('multiple', false), 'required' => (bool) $g->bool('required', false), 'choices' => array_values($choices)];
        }

        return $out;
    }

    /**
     * Choix faits pour un article : vérifiés avec la carte, dans l'ordre de la carte, avec leur prix.
     *
     * @param list<array{group: string, choice: string}> $chosen
     *
     * @return list<array{group: string, choice: string, price: int, articleId?: int}>
     */
    public static function resolve(Article $article, array $chosen): array
    {
        $wanted = [];
        foreach ($chosen as $c) {
            $wanted[$c['group']][$c['choice']] = true;
        }
        $out = [];
        foreach ($article->getOptions() as $group) {
            $picked = $wanted[$group['name']] ?? [];
            unset($wanted[$group['name']]);
            $found = 0;
            foreach ($group['choices'] as $choice) {
                if (isset($picked[$choice['name']])) {
                    unset($picked[$choice['name']]);
                    $out[] = ['group' => $group['name'], 'choice' => $choice['name'], 'price' => $choice['price']] + (isset($choice['articleId']) ? ['articleId' => $choice['articleId']] : []);
                    ++$found;
                }
            }
            if ([] !== $picked) {
                throw new BusinessRuleException([sprintf('« %s » : un choix n\'est plus proposé, rechargez la carte.', $article->getName())]);
            }
            if ($found > 1 && !$group['multiple']) {
                throw new BusinessRuleException([sprintf('« %s » : un seul choix pour « %s ».', $article->getName(), $group['name'])]);
            }
            if (0 === $found && $group['required']) {
                throw new BusinessRuleException([sprintf('« %s » : choisissez « %s ».', $article->getName(), $group['name'])]);
            }
        }
        if ([] !== $wanted) {
            throw new BusinessRuleException([sprintf('« %s » : un choix n\'est plus proposé, rechargez la carte.', $article->getName())]);
        }

        return $out;
    }

    /** @return list<array{group: string, choice: string}> choix lus dans une ligne de commande ou de ticket */
    public static function chosen(Payload $line): array
    {
        return array_map(static fn (Payload $o) => ['group' => (string) $o->string('group', '', 40), 'choice' => (string) $o->string('choice', '', 120)], \array_slice($line->list('options'), 0, 60));
    }

    /** « Saignant, Double fromage » @param list<array{group: string, choice: string, price: int}> $options */
    public static function text(array $options): string
    {
        return implode(', ', array_column($options, 'choice'));
    }

    /** Qui prépare l'article : choisi dans la carte, sinon le bar pour les boissons et la cuisine pour le reste. */
    public static function station(Article $article): string
    {
        return $article->getStation() ?? (SalesTable::FOOD === SalesTable::family($article->getCategory(), $article->getCafe()->getCategoryFamilies()) ? self::KITCHEN : self::BAR);
    }
}
