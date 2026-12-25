<?php

namespace App\Service\Analytics;

use App\Entity\Article;
use App\Entity\Cafe;
use App\Entity\SaleLine;
use App\Enum\DocumentStatus;
use App\Service\Text;
use Doctrine\ORM\EntityManagerInterface;
use App\Service\Trade\Lexicon;

/**
 * Rapports pour agir sur le chiffre d'affaires (gérant et propriétaire) :
 *  - comparer une journée, une semaine ou un mois à une autre période (la précédente, une date choisie,
 *    ou la moyenne des 4 précédentes), au total, par famille, par catégorie et produit par produit ;
 *  - des pistes chiffrées : ce qu'il faut vendre par jour pour finir le mois au-dessus du précédent,
 *    les produits qui perdent ou gagnent du terrain, le jour de la semaine le plus faible, ce que rapporterait
 *    un peu plus de cuisine ou de desserts.
 */
final class SalesReport
{
    private const WEEKDAYS = [1 => 'lundi', 2 => 'mardi', 3 => 'mercredi', 4 => 'jeudi', 5 => 'vendredi', 6 => 'samedi', 7 => 'dimanche'];
    private const MONTHS = ['janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre'];
    /** Hausse visée par rapport au mois précédent pour l'objectif du mois */
    public const MONTH_GROWTH = 5;

    /** @var array<int, array{0: string, 1: string}> */
    private array $byId = [];
    /** @var array<string, array{0: string, 1: string}> */
    private array $byName = [];

    /** @var array<string, true> articles vendus au poids (quantités en grammes), par nom normalisé */
    private array $weighed = [];

    public function __construct(private readonly EntityManagerInterface $em)
    {
    }

    /**
     * @param string $period  day, week, month ou year
     * @param string $against previous (période d'avant : semaine d'avant pour un jour), average (moyenne des 4 précédentes) ou date
     *
     * @return array<string, mixed>
     */
    public function compare(Cafe $cafe, string $period, \DateTimeImmutable $a, string $against = 'previous', ?\DateTimeImmutable $b = null): array
    {
        $this->loadArticles($cafe);
        [$aFrom, $aTo] = self::bounds($period, $a);
        // Une semaine, un mois ou une année en cours se compare sur le même nombre de jours
        $cut = null;
        if ($aTo > $a) {
            $aTo = $a;
            $cut = (int) $aFrom->diff($aTo)->days;
        }
        $periods = match ($against) {
            'date' => [self::bounds($period, $b ?? $a)],
            'average' => array_map(fn (int $k) => $this->shift($period, $aFrom, $k, $cut), [1, 2, 3, 4]),
            default => [$this->shift($period, $aFrom, 1, $cut)],
        };
        if ('date' === $against && null !== $cut) {
            $periods[0][1] = min($periods[0][1], $periods[0][0]->modify('+'.$cut.' days'));
        }

        $sideA = $this->totals($cafe, [[$aFrom, $aTo]]);
        $sideB = $this->totals($cafe, $periods);
        $count = 'average' === $against ? max(1, $sideB['periodsWithSales']) : 1;
        $sideB = self::divide($sideB, $count);

        $products = [];
        foreach ($sideA['items'] + $sideB['items'] as $key => $_) {
            $x = $sideA['items'][$key] ?? null;
            $y = $sideB['items'][$key] ?? null;
            $info = $x ?? $y;
            $products[] = [
                'name' => $info['name'], 'category' => $info['category'], 'family' => $info['family'], 'weighed' => $info['weighed'] ?? false,
                'quantityA' => $x['quantity'] ?? 0, 'quantityB' => $y['quantity'] ?? 0,
                'amountA' => $x['amount'] ?? 0, 'amountB' => $y['amount'] ?? 0,
                'difference' => ($x['amount'] ?? 0) - ($y['amount'] ?? 0),
            ];
        }
        usort($products, static fn ($p, $q) => abs($q['difference']) <=> abs($p['difference']) ?: strcmp($p['name'], $q['name']));
        $categories = [];
        foreach ($products as $p) {
            $c = &$categories[$p['category']];
            $c ??= ['name' => $p['category'], 'family' => $p['family'], 'amountA' => 0, 'amountB' => 0, 'quantityA' => 0, 'quantityB' => 0];
            foreach (['amountA', 'amountB', 'quantityA', 'quantityB'] as $k) {
                $c[$k] += $p['weighed'] && str_starts_with($k, 'quantity') ? 0 : $p[$k];
            }
            unset($c);
        }
        $categories = array_values($categories);
        usort($categories, static fn ($p, $q) => $q['amountA'] + $q['amountB'] <=> $p['amountA'] + $p['amountB']);

        return [
            'period' => $period,
            'against' => $against,
            'a' => ['from' => $aFrom->format('Y-m-d'), 'to' => $aTo->format('Y-m-d'), 'label' => self::label($period, $aFrom, $aTo)] + self::summary($sideA),
            'b' => [
                'from' => $periods[0][0]->format('Y-m-d'), 'to' => $periods[0][1]->format('Y-m-d'),
                'label' => 'average' === $against
                    ? sprintf('Moyenne des %d %s', $count, match ($period) { 'day' => 'derniers '.self::WEEKDAYS[(int) $a->format('N')].'s', 'week' => 'semaines précédentes', 'year' => 'années précédentes', default => 'mois précédents' })
                    : self::label($period, $periods[0][0], $periods[0][1]),
            ] + self::summary($sideB),
            'series' => 'day' === $period ? null : [
                'unit' => 'year' === $period ? 'month' : 'day',
                'a' => $this->series($cafe, $period, [[$aFrom, $aTo]], 1),
                'b' => $this->series($cafe, $period, $periods, $count),
            ],
            'categories' => $categories,
            'products' => $products,
        ];
    }

    /**
     * Pistes pour vendre plus, calculées sur les ventes jusqu'au jour donné.
     *
     * @return array<string, mixed>
     */
    public function levers(Cafe $cafe, \DateTimeImmutable $day): array
    {
        $this->loadArticles($cafe);
        $day = $day->setTime(0, 0);
        $levers = [];

        // 1. Objectif du mois : finir au-dessus du mois précédent
        $monthStart = $day->modify('first day of this month');
        $previousStart = $monthStart->modify('-1 month');
        $mtd = $this->totals($cafe, [[$monthStart, $day]]);
        $previous = $this->totals($cafe, [[$previousStart, $monthStart->modify('-1 day')]]);
        $daysInMonth = (int) $day->format('t');
        // Le jour de vente en cours n'est pas fini : le rythme se prend sur les jours finis, et aujourd'hui compte dans les jours qui restent
        $running = $day->format('Y-m-d') === $cafe->businessDay()->format('Y-m-d');
        $todayRevenue = $running ? $this->totals($cafe, [[$day, $day]])['revenue'] : 0;
        $elapsed = (int) $day->format('j') - ($running ? 1 : 0);
        $remaining = $daysInMonth - $elapsed;
        if ($previous['revenue'] > 0) {
            $goal = (int) round($previous['revenue'] * (100 + self::MONTH_GROWTH) / 100);
            $pace = $elapsed > 0 ? (int) round(($mtd['revenue'] - $todayRevenue) / $elapsed) : 0;
            $projection = $mtd['revenue'] - $todayRevenue + $pace * $remaining;
            $needed = $remaining > 0 ? (int) ceil(max(0, $goal - $mtd['revenue'] + $todayRevenue) / $remaining) : 0;
            $levers[] = [
                'kind' => 'month',
                'tone' => $projection >= $goal ? 'ok' : 'warn',
                'title' => sprintf('Objectif de %s : %s', self::MONTHS[(int) $day->format('n') - 1], self::dt($goal)),
                'text' => $remaining > 0
                    ? sprintf('Le mois précédent a fait %s ; +%d %% donne %s. Vous êtes à %s après %d jours (%s par jour). Il faut vendre %s par jour sur les %d jours qui restent%s.',
                        self::dt($previous['revenue']), self::MONTH_GROWTH, self::dt($goal), self::dt($mtd['revenue']), $elapsed, self::dt($pace), self::dt($needed), $remaining,
                        $needed > $pace ? sprintf(', soit %s de plus par jour qu\'aujourd\'hui', self::dt($needed - $pace)) : ' : le rythme actuel suffit')
                    : sprintf('Le mois est terminé à %s pour un objectif de %s.', self::dt($mtd['revenue']), self::dt($goal)),
                'impact' => max(0, $goal - $projection),
                'figures' => ['goal' => $goal, 'monthToDate' => $mtd['revenue'], 'pace' => $pace, 'neededPerDay' => $needed, 'remainingDays' => $remaining, 'projection' => $projection],
            ];
        }

        // 2. Produits qui perdent ou gagnent : 4 dernières semaines contre les 4 d'avant
        $recentFrom = $day->modify('-27 days');
        $recent = $this->totals($cafe, [[$recentFrom, $day]]);
        $before = $this->totals($cafe, [[$recentFrom->modify('-28 days'), $recentFrom->modify('-1 day')]]);
        $moves = [];
        foreach ($recent['items'] + $before['items'] as $key => $_) {
            $x = $recent['items'][$key] ?? null;
            $y = $before['items'][$key] ?? null;
            $moves[] = ['name' => ($x ?? $y)['name'], 'category' => ($x ?? $y)['category'], 'quantityA' => $x['quantity'] ?? 0, 'quantityB' => $y['quantity'] ?? 0,
                'difference' => ($x['amount'] ?? 0) - ($y['amount'] ?? 0)];
        }
        usort($moves, static fn ($p, $q) => $p['difference'] <=> $q['difference']);
        $losers = array_values(array_filter(\array_slice($moves, 0, 5), static fn ($m) => $m['difference'] < 0 && $m['quantityB'] >= 8));
        if ([] !== $losers) {
            $lost = -array_sum(array_column($losers, 'difference'));
            $levers[] = [
                'kind' => 'falling', 'tone' => 'warn',
                'title' => sprintf('%d produits en recul : %s de moins sur 4 semaines', \count($losers), self::dt($lost)),
                'text' => 'Comparé aux 4 semaines d\'avant. À remettre en avant : conseil de l\'équipe, affichage, rupture de stock à vérifier.',
                'impact' => $lost, 'items' => $losers,
            ];
        }
        $winners = array_values(array_filter(array_reverse(\array_slice($moves, -5)), static fn ($m) => $m['difference'] > 0));
        if ([] !== $winners) {
            $levers[] = [
                'kind' => 'rising', 'tone' => 'ok',
                'title' => sprintf('Points forts : +%s sur 4 semaines', self::dt(array_sum(array_column($winners, 'difference')))),
                'text' => 'Ces produits progressent : gardez-les en stock et proposez-les en premier.',
                'impact' => 0, 'items' => $winners,
            ];
        }

        // 3. Jour de la semaine le plus faible (8 dernières semaines)
        $daily = $this->daily($cafe, $day->modify('-55 days'), $day);
        $byWeekday = [];
        foreach ($daily as $date => $revenue) {
            $byWeekday[(int) (new \DateTimeImmutable($date))->format('N')][] = $revenue;
        }
        $averages = array_map(static fn (array $v) => (int) round(array_sum($v) / \count($v)), $byWeekday);
        if (\count($averages) >= 3) {
            asort($averages);
            $weakest = array_key_first($averages);
            $mean = (int) round(array_sum($averages) / \count($averages));
            $best = array_key_last($averages);
            $gap = $mean - $averages[$weakest];
            if ($gap > 0) {
                $levers[] = [
                    'kind' => 'weekday', 'tone' => 'info',
                    'title' => sprintf('Le %s est le jour le plus faible : %s en moyenne', self::WEEKDAYS[$weakest], self::dt($averages[$weakest])),
                    'text' => sprintf('La moyenne des jours est de %s et le %s fait %s. Amener le %s à la moyenne rapporterait %s par mois : formule du midi, soirée à thème, offre partenaire.',
                        self::dt($mean), self::WEEKDAYS[$best], self::dt($averages[$best]), self::WEEKDAYS[$weakest], self::dt($gap * 4)),
                    'impact' => $gap * 4,
                    'weekdays' => array_map(static fn (int $w, int $v) => ['day' => $w, 'label' => self::WEEKDAYS[$w], 'average' => $v], array_keys($averages), $averages),
                ];
            }
        }

        // 4. Panier : un peu plus de cuisine et de desserts
        if ($recent['revenue'] > 0) {
            $foodShare = round($recent['food'] / $recent['revenue'] * 100, 1);
            $openDays = max(1, \count(array_filter($daily, static fn ($v, $d) => $d >= $recentFrom->format('Y-m-d'), \ARRAY_FILTER_USE_BOTH)));
            $desserts = array_filter($recent['items'], static fn ($i) => str_contains(Text::key($i['category']), 'dessert') && !($i['weighed'] ?? false));
            // Jours de vente d'un mois, au rythme des 4 dernières semaines (pas 30 si le café ferme un jour par semaine)
            $monthDays = (int) round(min(28, $openDays) / 28 * 30);
            $dessertPrice = self::averagePrice($desserts);
            $foodItems = array_filter($recent['items'], static fn ($i) => SalesTable::FOOD === $i['family']);
            $foodPrice = self::averagePrice($foodItems);
            // « Cuisine » au restaurant, « À manger » au café
            $words = Lexicon::for($cafe->getBusinessType());
            $food = $words['food'];
            if ($dessertPrice > 0) {
                $perDay = (int) round(array_sum(array_column($desserts, 'quantity')) / $openDays);
                $levers[] = [
                    'kind' => 'basket', 'tone' => 'info',
                    'title' => sprintf('5 desserts de plus par jour : +%s par mois', self::dt($dessertPrice * 5 * $monthDays)),
                    'text' => sprintf('Vous vendez %d desserts par jour en moyenne (%s le dessert). %s : %s %% du chiffre sur 4 semaines. Boissons : %s %%. Proposez un dessert à chaque client.',
                        $perDay, self::dt($dessertPrice), $food, self::num($foodShare), self::num(round($recent['drinks'] / $recent['revenue'] * 100, 1))),
                    'impact' => $dessertPrice * 5 * $monthDays,
                ];
            } elseif ($foodPrice > 0 && 'family' === $words['splitBy']) {
                $levers[] = [
                    'kind' => 'basket', 'tone' => 'info',
                    'title' => sprintf('%s : 5 ventes de plus par jour, +%s par mois', $food, self::dt($foodPrice * 5 * $monthDays)),
                    'text' => sprintf('%s : %s %% du chiffre sur 4 semaines, %s l\'article en moyenne.', $food, self::num($foodShare), self::dt($foodPrice)),
                    'impact' => $foodPrice * 5 * $monthDays,
                ];
            }
        }

        return ['date' => $day->format('Y-m-d'), 'levers' => $levers];
    }

    /** @return array{0: \DateTimeImmutable, 1: \DateTimeImmutable} */
    public static function bounds(string $period, \DateTimeImmutable $d): array
    {
        $d = $d->setTime(0, 0);

        return match ($period) {
            'week' => [$from = $d->modify('-'.((int) $d->format('N') - 1).' days'), $from->modify('+6 days')],
            'month' => [$d->modify('first day of this month'), $d->modify('last day of this month')],
            'year' => [$d->modify('first day of january this year'), $d->modify('last day of december this year')],
            default => [$d, $d],
        };
    }

    /** La k-ième période avant celle qui commence le jour donné (même nombre de jours pour un mois coupé). */
    private function shift(string $period, \DateTimeImmutable $from, int $k, ?int $cut): array
    {
        if ('month' === $period || 'year' === $period) {
            $start = $from->modify(sprintf('-%d %s', $k, 'month' === $period ? 'months' : 'years'));
            $end = 'month' === $period ? $start->modify('last day of this month') : $start->modify('last day of december this year');
            if (null !== $cut) {
                $end = min($end, $start->modify('+'.$cut.' days'));
            }

            return [$start, $end];
        }
        $start = $from->modify(sprintf('-%d days', 7 * $k));

        return [$start, 'week' === $period ? $start->modify('+'.($cut ?? 6).' days') : $start];
    }

    /**
     * Ventes cumulées sur une ou plusieurs périodes : chiffre, familles, produits.
     *
     * @param list<array{0: \DateTimeImmutable, 1: \DateTimeImmutable}> $periods
     *
     * @return array{revenue: int, food: int, drinks: int, other: int, quantity: int, days: int, periodsWithSales: int, items: array<string, array<string, mixed>>}
     */
    private function totals(Cafe $cafe, array $periods): array
    {
        $out = ['revenue' => 0, 'toVerify' => 0, 'food' => 0, 'drinks' => 0, 'other' => 0, 'quantity' => 0, 'days' => 0, 'periodsWithSales' => 0, 'items' => []];
        foreach ($periods as [$from, $to]) {
            // Part des ventes encore « à vérifier » (historique importé, clôtures pas validées) : l'Accueil ne la compte pas
            $out['toVerify'] += (int) $this->em->createQueryBuilder()->select('SUM(COALESCE(l.amount, 0))')
                ->from(SaleLine::class, 'l')->join('l.closure', 'c')
                ->where('c.cafe = :cafe AND c.status = :verify AND c.businessDate BETWEEN :a AND :b')
                ->setParameter('cafe', $cafe)->setParameter('verify', DocumentStatus::ToVerify)
                ->setParameter('a', $from)->setParameter('b', $to)->getQuery()->getSingleScalarResult();
            $rows = $this->em->createQueryBuilder()
                ->select('c.businessDate AS d', 'l.label AS label', 'IDENTITY(l.article) AS article', 'SUM(l.quantity) AS qty', 'SUM(COALESCE(l.amount, 0)) AS amount')
                ->from(SaleLine::class, 'l')->join('l.closure', 'c')
                ->where('c.cafe = :cafe AND c.status != :reading AND c.businessDate BETWEEN :a AND :b')
                ->setParameter('cafe', $cafe)->setParameter('reading', DocumentStatus::Reading)
                ->setParameter('a', $from)->setParameter('b', $to)
                ->groupBy('c.businessDate', 'l.label', 'l.article')
                ->getQuery()->getArrayResult();
            $days = [];
            foreach ($rows as $r) {
                [$name, $category] = (null !== $r['article'] ? ($this->byId[(int) $r['article']] ?? null) : null) ?? $this->byName[Text::key((string) $r['label'])] ?? [(string) $r['label'], SalesTable::OTHER];
                $family = SalesTable::family($category, $cafe->getCategoryFamilies());
                $amount = (int) $r['amount'];
                $key = Text::key($name);
                $item = &$out['items'][$key];
                $weighed = isset($this->weighed[$key]);
                $item ??= ['name' => $name, 'category' => $category, 'family' => $family, 'quantity' => 0, 'amount' => 0, 'weighed' => $weighed];
                $item['quantity'] += (int) $r['qty'];
                $item['amount'] += $amount;
                unset($item);
                $out['revenue'] += $amount;
                // Les grammes vendus au poids ne s'ajoutent pas aux pièces
                $out['quantity'] += $weighed ? 0 : (int) $r['qty'];
                $out[match ($family) { SalesTable::FOOD => 'food', SalesTable::DRINKS => 'drinks', default => 'other' }] += $amount;
                $d = $r['d'] instanceof \DateTimeInterface ? $r['d']->format('Y-m-d') : substr((string) $r['d'], 0, 10);
                $days[$d] = true;
            }
            $out['days'] += \count($days);
            $out['periodsWithSales'] += [] === $days ? 0 : 1;
        }

        return $out;
    }

    /**
     * Chiffre jour par jour (mois par mois pour une année) de chaque période, aligné sur le premier jour ;
     * moyenne des périodes quand il y en a plusieurs.
     *
     * @param list<array{0: \DateTimeImmutable, 1: \DateTimeImmutable}> $periods
     *
     * @return list<int>
     */
    private function series(Cafe $cafe, string $period, array $periods, int $count): array
    {
        $out = [];
        foreach ($periods as [$from, $to]) {
            foreach ($this->daily($cafe, $from, $to) as $d => $amount) {
                $date = new \DateTimeImmutable($d);
                $i = 'year' === $period ? (int) $date->format('n') - 1 : (int) $from->diff($date)->days;
                $out[$i] = ($out[$i] ?? 0) + $amount;
            }
        }
        $length = 'year' === $period ? 12 : ('week' === $period ? 7 : (int) $periods[0][0]->format('t'));
        $length = max($length, [] === $out ? 0 : max(array_keys($out)) + 1);

        return array_map(static fn (int $i) => (int) round(($out[$i] ?? 0) / max(1, $count)), range(0, $length - 1));
    }

    /** @return array<string, int> chiffre de chaque jour vendu */
    private function daily(Cafe $cafe, \DateTimeImmutable $from, \DateTimeImmutable $to): array
    {
        $rows = $this->em->createQueryBuilder()
            ->select('c.businessDate AS d', 'SUM(COALESCE(l.amount, 0)) AS amount')
            ->from(SaleLine::class, 'l')->join('l.closure', 'c')
            ->where('c.cafe = :cafe AND c.status != :reading AND c.businessDate BETWEEN :a AND :b')
            ->setParameter('cafe', $cafe)->setParameter('reading', DocumentStatus::Reading)
            ->setParameter('a', $from)->setParameter('b', $to)
            ->groupBy('c.businessDate')->getQuery()->getArrayResult();
        $out = [];
        foreach ($rows as $r) {
            $d = $r['d'] instanceof \DateTimeInterface ? $r['d']->format('Y-m-d') : substr((string) $r['d'], 0, 10);
            if ((int) $r['amount'] > 0) {
                $out[$d] = (int) $r['amount'];
            }
        }
        ksort($out);

        return $out;
    }

    private function loadArticles(Cafe $cafe): void
    {
        if ([] !== $this->byId) {
            return;
        }
        foreach ($this->em->getRepository(Article::class)->findBy(['cafe' => $cafe]) as $a) {
            $this->byId[$a->getId()] = $this->byName[Text::key($a->getName())] = [$a->getName(), $a->getCategory() ?: SalesTable::OTHER];
            if ($a->isSoldByWeight()) {
                $this->weighed[Text::key($a->getName())] = true;
            }
        }
    }

    private static function divide(array $side, int $count): array
    {
        if ($count <= 1) {
            return $side;
        }
        foreach (['revenue', 'toVerify', 'food', 'drinks', 'other', 'quantity', 'days'] as $k) {
            $side[$k] = (int) round($side[$k] / $count);
        }
        foreach ($side['items'] as &$i) {
            $i['quantity'] = (int) round($i['quantity'] / $count);
            $i['amount'] = (int) round($i['amount'] / $count);
        }

        return $side;
    }

    private static function summary(array $side): array
    {
        return [
            'revenue' => $side['revenue'], 'toVerify' => (int) ($side['toVerify'] ?? 0), 'food' => $side['food'], 'drinks' => $side['drinks'], 'other' => $side['other'],
            'quantity' => $side['quantity'], 'days' => $side['days'],
            'foodShare' => $side['revenue'] > 0 ? round($side['food'] / $side['revenue'] * 100, 1) : null,
            'drinksShare' => $side['revenue'] > 0 ? round($side['drinks'] / $side['revenue'] * 100, 1) : null,
            'perDay' => $side['days'] > 0 ? (int) round($side['revenue'] / $side['days']) : 0,
        ];
    }

    private static function label(string $period, \DateTimeImmutable $from, \DateTimeImmutable $to): string
    {
        return match ($period) {
            'week' => sprintf('Semaine du %s au %s', $from->format('d/m'), $to->format('d/m/Y')),
            'month' => ucfirst(self::MONTHS[(int) $from->format('n') - 1]).' '.$from->format('Y').((int) $to->format('j') < (int) $to->format('t') ? sprintf(' (1er au %d)', (int) $to->format('j')) : ''),
            'year' => 'Année '.$from->format('Y').($to->format('m-d') < '12-31' ? sprintf(' (jusqu\'au %s)', $to->format('d/m')) : ''),
            default => ucfirst(self::WEEKDAYS[(int) $from->format('N')]).' '.$from->format('d/m/Y'),
        };
    }

    /** @param array<string, array{quantity: int, amount: int}> $items */
    private static function averagePrice(array $items): int
    {
        // Prix moyen « par pièce » : sans les ventes au poids
        $items = array_filter($items, static fn (array $i) => !($i['weighed'] ?? false));
        $q = array_sum(array_column($items, 'quantity'));

        return $q > 0 ? (int) round(array_sum(array_column($items, 'amount')) / $q) : 0;
    }

    private static function dt(int $millimes): string
    {
        return number_format($millimes / 1000, 0, ',', ' ').' DT';
    }

    private static function num(float $v): string
    {
        return str_replace('.', ',', (string) $v);
    }
}
