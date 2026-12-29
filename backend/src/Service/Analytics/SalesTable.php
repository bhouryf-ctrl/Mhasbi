<?php

namespace App\Service\Analytics;

use App\Entity\Article;
use App\Entity\Cafe;
use App\Entity\SaleLine;
use App\Enum\DocumentStatus;
use App\Service\Export\AccountingExport;
use App\Service\Text;
use Doctrine\ORM\EntityManagerInterface;
use App\Service\Trade\Lexicon;

/**
 * Tableaux de ventes à la manière d'un classeur de restaurant : quantités vendues par produit, rangées par
 * famille (cuisine, boissons) et catégorie avec leurs sous-totaux, sur trois vues :
 *  - « month » : chaque jour d'un mois, et le total du mois ;
 *  - « year » : chaque mois des 12 derniers mois ;
 *  - « weekday » : chaque lundi (ou autre jour) de l'année, et la moyenne de ce jour.
 * En tête : chiffre d'affaires TTC, part cuisine et part boissons (montant et pourcentage) par colonne.
 */
final class SalesTable
{
    public const FOOD = 'Cuisine';
    public const DRINKS = 'Boissons';
    public const OTHER = 'Autres';
    private const WEEKDAYS = [1 => 'Lundi', 2 => 'Mardi', 3 => 'Mercredi', 4 => 'Jeudi', 5 => 'Vendredi', 6 => 'Samedi', 7 => 'Dimanche'];
    private const MONTHS = ['janv.', 'févr.', 'mars', 'avr.', 'mai', 'juin', 'juil.', 'août', 'sept.', 'oct.', 'nov.', 'déc.'];
    /** Mots qui désignent une catégorie de boissons ; les autres catégories de plats vont en cuisine */
    private const DRINK_WORDS = ['biere', 'vin', 'soft', 'vodka', 'gin', 'whisk', 'liqueur', 'mousseux', 'champagne', 'boisson', 'cafe', 'the', 'jus', 'cocktail',
        'aperitif', 'alcool', 'spiritueux', 'rhum', 'eau', 'soda', 'smoothie', 'milkshake', 'digestif', 'shot', 'bar', 'pression'];
    private const FOOD_WORDS = ['entree', 'plat', 'tapas', 'viande', 'poisson', 'volaille', 'pate', 'pizza', 'dessert', 'salade', 'sandwich', 'burger', 'cuisine',
        'grill', 'menu', 'patisserie', 'gateau', 'crepe', 'snack', 'petit dejeuner', 'brunch', 'fromage', 'soupe', 'accompagnement', 'enfant',
        // Cuisine tunisienne et autres plats courants
        'couscous', 'ojja', 'lablabi', 'brik', 'kafteji', 'makloub', 'fricasse', 'mlawi', 'chapati', 'baguette', 'omelette', 'glace', 'viennoiserie',
        'formule', 'specialite', 'tajine', 'chorba', 'mechoui', 'tabouna', 'mloukhia', 'kamounia', 'chakchouka', 'sucre', 'oeuf', 'panini', 'tacos', 'wrap'];
    /** Mots qui l'emportent sur les boissons : « café gourmand », « barbecue », « bar à salades » sont de la cuisine */
    private const FOOD_FIRST = ['gourmand', 'barbecue', 'salade', 'glace', 'grillade'];

    public function __construct(private readonly EntityManagerInterface $em)
    {
    }

    /**
     * Famille d'une catégorie de la carte : cuisine, boissons ou autres (chicha, tabac, divers).
     * Le choix du propriétaire (réglage par catégorie) passe avant la reconnaissance par mots.
     *
     * @param array<string, string> $chosen clé de catégorie (Text::key) => famille
     */
    public static function family(?string $category, array $chosen = []): string
    {
        $picked = $chosen[Text::key((string) $category)] ?? null;
        if (\in_array($picked, [self::FOOD, self::DRINKS, self::OTHER], true)) {
            return $picked;
        }
        $key = ' '.Text::key((string) $category).' ';
        if (\count(self::$families) >= 2000) {
            self::$families = [];
        }

        return self::$families[$key] ??= self::familyOf($key);
    }

    /** @var array<string, string> famille déjà trouvée de chaque catégorie */
    private static array $families = [];

    private static function familyOf(string $key): string
    {
        foreach (self::FOOD_FIRST as $w) {
            if (preg_match('/\b'.preg_quote($w, '/').'/', $key)) {
                return self::FOOD;
            }
        }
        foreach (self::DRINK_WORDS as $w) {
            if (preg_match('/\b'.preg_quote($w, '/').(\in_array($w, ['bar', 'the', 'vin', 'eau', 'gin'], true) ? '[sx]?\b' : '').'/', $key)) {
                return self::DRINKS;
            }
        }
        foreach (self::FOOD_WORDS as $w) {
            if (preg_match('/\b'.preg_quote($w, '/').'/', $key)) {
                return self::FOOD;
            }
        }

        return self::OTHER;
    }

    /** @return array<string, mixed> */
    public function table(Cafe $cafe, string $view, \DateTimeImmutable $today, ?string $month = null, ?int $weekday = null): array
    {
        $today = $today->setTime(0, 0);
        [$columns, $from, $to, $columnOf] = match ($view) {
            'year' => $this->yearColumns($today),
            'weekday' => $this->weekdayColumns($today, $weekday ?? (int) $today->format('N')),
            default => $this->monthColumns($today, $month),
        };

        $rows = $this->em->createQueryBuilder()
            ->select('c.businessDate AS d', 'l.label AS label', 'IDENTITY(l.article) AS article', 'SUM(l.quantity) AS qty', 'SUM(COALESCE(l.amount, 0)) AS amount')
            ->from(SaleLine::class, 'l')->join('l.closure', 'c')
            ->where('c.cafe = :cafe AND c.status != :reading AND c.businessDate BETWEEN :a AND :b')
            ->setParameter('cafe', $cafe)->setParameter('reading', DocumentStatus::Reading)
            ->setParameter('a', $from)->setParameter('b', $to)
            ->groupBy('c.businessDate', 'l.label', 'l.article')
            ->getQuery()->getArrayResult();
        $byId = [];
        $byName = [];
        foreach ($this->em->getRepository(Article::class)->findBy(['cafe' => $cafe]) as $a) {
            $byId[$a->getId()] = $byName[Text::key($a->getName())] = [$a->getName(), $a->getCategory() ?: self::OTHER, $a->getPosition(), $a->isSoldByWeight()];
        }

        $n = \count($columns);
        $zero = array_fill(0, $n, 0);
        $revenue = ['all' => $zero, self::FOOD => $zero, self::DRINKS => $zero, self::OTHER => $zero];
        $items = [];
        $seen = [];
        foreach ($rows as $r) {
            $date = $r['d'] instanceof \DateTimeInterface ? \DateTimeImmutable::createFromInterface($r['d']) : new \DateTimeImmutable((string) $r['d']);
            $i = $columnOf($date);
            if (null === $i) {
                continue;
            }
            $seen[$i] = true;
            $info = (null !== $r['article'] ? ($byId[(int) $r['article']] ?? null) : null) ?? $byName[Text::key((string) $r['label'])] ?? [(string) $r['label'], self::OTHER, 999];
            [$name, $category] = $info;
            $family = self::family($category, $cafe->getCategoryFamilies());
            $item = &$items[$family][$category][$name];
            $item ??= ['name' => $name, 'values' => $zero, 'amount' => 0, 'position' => $info[2], 'weighed' => $info[3] ?? false];
            $item['values'][$i] += (int) $r['qty'];
            $item['amount'] += (int) $r['amount'];
            unset($item);
            $revenue['all'][$i] += (int) $r['amount'];
            $revenue[$family][$i] += (int) $r['amount'];
        }

        // Moyenne : sur les colonnes où l'établissement a vendu (jours fermés exclus)
        $open = max(1, \count($seen));
        $average = static fn (array $values): float => round(array_sum($values) / $open, 1);
        $groups = [];
        foreach ([self::FOOD, self::DRINKS, self::OTHER] as $family) {
            if (empty($items[$family])) {
                continue;
            }
            $categories = [];
            foreach ($items[$family] as $category => $list) {
                $size = static fn (array $x): float => array_sum($x['values']) / ($x['weighed'] ? 1000 : 1);
                usort($list, static fn ($a, $b) => $size($b) <=> $size($a) ?: strcmp($a['name'], $b['name']));
                $totals = $zero;
                foreach ($list as $item) {
                    // Les grammes vendus au poids ne s'ajoutent pas aux pièces de la catégorie
                    foreach ($item['weighed'] ? [] : $item['values'] as $i => $v) {
                        $totals[$i] += $v;
                    }
                }
                $categories[] = [
                    'name' => $category,
                    'values' => $totals, 'total' => array_sum($totals), 'average' => $average($totals),
                    'items' => array_map(static fn ($item) => ['name' => $item['name'], 'values' => $item['values'], 'total' => array_sum($item['values']), 'average' => $average($item['values']), 'amount' => $item['amount'], 'weighed' => $item['weighed']], $list),
                ];
            }
            usort($categories, static fn ($a, $b) => $b['total'] <=> $a['total']);
            $groups[] = ['family' => $family, 'revenue' => $revenue[$family], 'total' => array_sum($revenue[$family]), 'categories' => $categories];
        }
        $share = static fn (array $part): array => array_map(static fn (int $v, int $all) => $all > 0 ? round($v / $all * 100, 1) : null, $part, $revenue['all']);

        return [
            'view' => $view,
            'columns' => $columns,
            'revenue' => [
                'all' => $revenue['all'], 'food' => $revenue[self::FOOD], 'drinks' => $revenue[self::DRINKS], 'other' => $revenue[self::OTHER],
                'foodShare' => $share($revenue[self::FOOD]), 'drinksShare' => $share($revenue[self::DRINKS]),
                'total' => array_sum($revenue['all']), 'foodTotal' => array_sum($revenue[self::FOOD]), 'drinksTotal' => array_sum($revenue[self::DRINKS]),
                'average' => (int) round(array_sum($revenue['all']) / $open), 'openColumns' => \count($seen),
            ],
            'groups' => $groups,
        ];
    }

    /** Le même tableau en CSV pour Excel (« ; », virgule décimale), sous-totaux par catégorie compris. */
    public function csv(array $table, Cafe $cafe): string
    {
        $labels = array_column($table['columns'], 'label');
        // Les mots suivent l'activité ; sans familles (épicerie, boutique…), le détail est par catégorie
        $words = Lexicon::for($cafe->getBusinessType());
        $families = 'family' === $words['splitBy'];
        $label = static fn (string $family): string => self::FOOD === $family ? $words['food'] : $family;
        $header = [...($families ? ['Famille'] : []), 'Catégorie', 'Produit', ...$labels, 'Total', 'Moyenne'];
        $money = static fn (int $m): string => number_format($m / 1000, 3, ',', '');
        $pct = static fn (?float $p): string => null === $p ? '' : number_format($p, 1, ',', '').' %';
        $num = static fn (float $v): string => str_replace('.', ',', (string) $v);
        $r = $table['revenue'];
        $rows = [
            ['', '', 'Chiffre d\'affaires TTC', ...array_map($money, $r['all']), $money($r['total']), $money($r['average'])],
            ['', '', 'CA '.mb_strtolower($words['food']), ...array_map($money, $r['food']), $money($r['foodTotal']), ''],
            ['', '', '% '.mb_strtolower($words['food']), ...array_map($pct, $r['foodShare']), $pct($r['total'] > 0 ? round($r['foodTotal'] / $r['total'] * 100, 1) : null), ''],
            ['', '', 'CA boissons', ...array_map($money, $r['drinks']), $money($r['drinksTotal']), ''],
            ['', '', '% boissons', ...array_map($pct, $r['drinksShare']), $pct($r['total'] > 0 ? round($r['drinksTotal'] / $r['total'] * 100, 1) : null), ''],
            [],
        ];
        if (!$families) {
            $rows = [\array_slice($rows[0], 1), []];
        }
        foreach ($table['groups'] as $g) {
            foreach ($g['categories'] as $c) {
                $rows[] = [...($families ? [$label($g['family'])] : []), $c['name'], 'Total '.$c['name'], ...array_map('strval', $c['values']), (string) $c['total'], $num($c['average'])];
                foreach ($c['items'] as $item) {
                    $rows[] = [...($families ? [$label($g['family'])] : []), $c['name'], $item['name'], ...array_map('strval', $item['values']), (string) $item['total'], $num($item['average'])];
                }
            }
        }

        return AccountingExport::csv($header, $rows);
    }

    /** @return array{0: list<array{key: string, label: string}>, 1: \DateTimeImmutable, 2: \DateTimeImmutable, 3: \Closure} */
    private function monthColumns(\DateTimeImmutable $today, ?string $month): array
    {
        $first = null !== $month && preg_match('/^\d{4}-\d{2}$/', $month) ? new \DateTimeImmutable($month.'-01') : $today->modify('first day of this month');
        $last = $first->modify('last day of this month');
        $columns = [];
        for ($d = $first; $d <= $last; $d = $d->modify('+1 day')) {
            $columns[] = ['key' => $d->format('Y-m-d'), 'label' => mb_substr(self::WEEKDAYS[(int) $d->format('N')], 0, 3).' '.$d->format('j')];
        }

        return [$columns, $first, $last, static fn (\DateTimeImmutable $d): int => (int) $d->format('j') - 1];
    }

    private function yearColumns(\DateTimeImmutable $today): array
    {
        $first = $today->modify('first day of this month')->modify('-11 months');
        $columns = [];
        for ($m = $first; $m <= $today; $m = $m->modify('+1 month')) {
            $columns[] = ['key' => $m->format('Y-m'), 'label' => self::MONTHS[(int) $m->format('n') - 1].' '.$m->format('y')];
        }
        $index = array_flip(array_column($columns, 'key'));

        return [$columns, $first, $today, static fn (\DateTimeImmutable $d): ?int => $index[$d->format('Y-m')] ?? null];
    }

    private function weekdayColumns(\DateTimeImmutable $today, int $weekday): array
    {
        $weekday = max(1, min(7, $weekday));
        $last = $today->modify(sprintf('-%d days', ((int) $today->format('N') - $weekday + 7) % 7));
        $first = $last->modify('-51 weeks');
        $columns = [];
        for ($d = $first; $d <= $last; $d = $d->modify('+7 days')) {
            $columns[] = ['key' => $d->format('Y-m-d'), 'label' => $d->format('d/m')];
        }
        $index = array_flip(array_column($columns, 'key'));

        return [$columns, $first, $last, static fn (\DateTimeImmutable $d): ?int => $index[$d->format('Y-m-d')] ?? null];
    }
}
