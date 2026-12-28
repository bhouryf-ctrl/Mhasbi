<?php

namespace App\Service\Menu;

use App\Api\Payload;
use App\Entity\Article;
use App\Entity\Cafe;
use App\Exception\BusinessRuleException;

/**
 * Prix selon l'heure : « de 16 h à 19 h en semaine, boissons à −20 % ». Le prix de la carte reste la base ; la règle
 * s'applique au moment de la commande ou de la vente, et la ligne garde le prix payé.
 *
 * Règle : { id, name, days (1 lundi … 7 dimanche), from, to (« HH:MM », peut passer minuit), percent (−90 à 100, sans 0),
 * categories, articles (vides tous les deux : toute la carte) }. La première règle qui convient l'emporte : jamais deux remises.
 *
 * @phpstan-type Rule array{id: string, name: string, days: list<int>, from: string, to: string, percent: int, categories: list<string>, articles: list<int>}
 */
final class TimedPrices
{
    private const MAX_RULES = 12;

    /** Prix arrondi aux 50 millimes : la plus petite pièce rendue au comptoir */
    private const STEP = 50;

    public static function price(Article $article, ?\DateTimeImmutable $at = null): int
    {
        $rule = self::rule($article, $at ?? new \DateTimeImmutable());

        return null === $rule ? $article->getSalePrice() : self::changed($article->getSalePrice(), $rule['percent']);
    }

    /** @return Rule|null règle en cours pour cet article */
    public static function rule(Article $article, \DateTimeImmutable $at): ?array
    {
        foreach ($article->getCafe()->getPriceRules() as $rule) {
            if (self::covers($rule, $article) && self::runs($rule, $at)) {
                return $rule;
            }
        }

        return null;
    }

    /**
     * Prix de l'article aux autres heures, dans l'ordre des règles : l'application change de prix toute seule, même sans réseau.
     *
     * @return list<array{name: string, days: list<int>, from: string, to: string, price: int}>
     */
    public static function schedule(Article $article): array
    {
        $out = [];
        foreach ($article->getCafe()->getPriceRules() as $rule) {
            if (self::covers($rule, $article)) {
                $out[] = ['name' => $rule['name'], 'days' => $rule['days'], 'from' => $rule['from'], 'to' => $rule['to'], 'price' => self::changed($article->getSalePrice(), $rule['percent'])];
            }
        }

        return $out;
    }

    /**
     * Prix montré au client maintenant ; « before » : le prix habituel, barré quand il baisse ; « until » : fin de l'offre.
     *
     * @param iterable<Article> $articles
     *
     * @return array<int, array{now: int, before: ?int, until: ?string}>
     */
    public static function shown(iterable $articles): array
    {
        $out = [];
        $at = new \DateTimeImmutable();
        foreach ($articles as $a) {
            $now = self::price($a, $at);
            $lower = $now < $a->getSalePrice();
            $out[(int) $a->getId()] = ['now' => $now, 'before' => $lower ? $a->getSalePrice() : null, 'until' => $lower ? self::rule($a, $at)['to'] ?? null : null];
        }

        return $out;
    }

    /**
     * @param list<Payload> $rules
     * @param list<Article> $articles articles de l'établissement
     *
     * @return list<Rule>
     */
    public static function read(array $rules, array $articles): array
    {
        if (\count($rules) > self::MAX_RULES) {
            throw new BusinessRuleException([sprintf('%d horaires de prix au plus.', self::MAX_RULES)]);
        }
        $ids = array_map(static fn (Article $a) => (int) $a->getId(), $articles);
        $known = array_filter(array_map(static fn (Article $a) => $a->getCategory(), $articles));
        $out = [];
        foreach ($rules as $r) {
            $name = trim($r->requiredString('name', 40));
            $days = array_values(array_unique(array_filter($r->ints('days'), static fn (int $d) => $d >= 1 && $d <= 7)));
            sort($days);
            if ([] === $days) {
                throw new BusinessRuleException([sprintf('« %s » : choisissez au moins un jour.', $name)]);
            }
            [$from, $to] = [self::clock($r->time('from')), self::clock($r->time('to'))];
            if ($from === $to) {
                throw new BusinessRuleException([sprintf('« %s » : l\'heure de fin est la même que l\'heure de début.', $name)]);
            }
            $percent = (int) $r->int('percent', 0);
            if (0 === $percent || $percent < -90 || $percent > 100) {
                throw new BusinessRuleException([sprintf('« %s » : le changement de prix va de −90 %% à +100 %%.', $name)]);
            }
            // Une catégorie renommée ou un article supprimé ne doit pas élargir la règle à toute la carte
            $categories = array_values(array_intersect(array_unique($r->strings('categories')), $known));
            $picked = array_values(array_intersect(array_unique($r->ints('articles')), $ids));
            if ([] === $categories && [] === $picked && ([] !== $r->strings('categories') || [] !== $r->ints('articles'))) {
                throw new BusinessRuleException([sprintf('« %s » : ses articles ne sont plus à la carte, choisissez-en d\'autres.', $name)]);
            }
            $id = (string) $r->string('id', '', 12);
            $out[] = ['id' => '' === $id ? bin2hex(random_bytes(4)) : $id, 'name' => $name, 'days' => $days, 'from' => $from, 'to' => $to, 'percent' => $percent, 'categories' => $categories, 'articles' => $picked];
        }

        return $out;
    }

    /** @param Rule $rule */
    private static function covers(array $rule, Article $article): bool
    {
        return ([] === $rule['categories'] && [] === $rule['articles'])
            || \in_array($article->getCategory(), $rule['categories'], true)
            || \in_array($article->getId(), $rule['articles'], true);
    }

    /** @param Rule $rule */
    private static function runs(array $rule, \DateTimeImmutable $at): bool
    {
        [$clock, $day] = [$at->format('H:i'), (int) $at->format('N')];
        if ($rule['from'] < $rule['to']) {
            return \in_array($day, $rule['days'], true) && $clock >= $rule['from'] && $clock < $rule['to'];
        }

        // Passe minuit : après minuit, c'est encore la soirée de la veille
        return (\in_array($day, $rule['days'], true) && $clock >= $rule['from'])
            || (\in_array(1 === $day ? 7 : $day - 1, $rule['days'], true) && $clock < $rule['to']);
    }

    private static function changed(int $price, int $percent): int
    {
        return $price <= 0 ? $price : max(self::STEP, (int) round($price * (100 + $percent) / 100 / self::STEP) * self::STEP);
    }

    private static function clock(int $minutes): string
    {
        return sprintf('%02d:%02d', intdiv($minutes, 60), $minutes % 60);
    }
}
