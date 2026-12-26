<?php

namespace App\Service\Analytics;

use App\Entity\Article;
use App\Entity\Cafe;
use App\Service\Accounting\AccountingReport;
use App\Service\Accounting\Period;
use App\Service\Leak\LeakAnalyzer;
use Doctrine\ORM\EntityManagerInterface;

/**
 * « Que faire cette semaine » : au plus 3 décisions chiffrées, chacune avec ce qu'elle rapporte par semaine
 * et l'écran où agir. Sources :
 * - prix : un gros vendeur peu rentable (classement de la carte) dont le prix peut monter un peu ;
 * - carte : un produit rentable mais peu vendu, à mettre en avant ;
 * - fuite : le produit qui fuit le plus sur les 4 dernières semaines, ou un manque de caisse ;
 * - charge : une charge du mois en nette hausse par rapport aux 3 mois d'avant.
 * Les gains sont des estimations prudentes, toujours expliquées.
 */
final class WeeklyDecisions
{
    /** Hausse de prix proposée au plus, et arrondi du prix TTC (100 millimes) */
    private const MAX_RAISE = 0.10;
    private const PRICE_STEP = 100;
    /** Un produit mis en avant : on compte 1 vente de plus sur 4 */
    private const PROMOTE_LIFT = 0.25;
    /** Une charge est signalée si elle dépasse sa moyenne de plus de 15 % et de 20 DT */
    private const CHARGE_RISE = 0.15;
    private const CHARGE_MIN = 20_000;

    public function __construct(
        private readonly MenuMatrix $matrix,
        private readonly AccountingReport $report,
        private readonly LeakAnalyzer $leaks,
        private readonly EntityManagerInterface $em,
    ) {
    }

    /** @return array{decisions: list<array<string, mixed>>, notice: string} */
    public function build(Cafe $cafe, \DateTimeImmutable $today, bool $withLeaks): array
    {
        $today = $today->setTime(0, 0);
        $decisions = [];
        $matrix = $this->matrix->build($cafe, $today, 90);
        // Établissement récent : les ventes par semaine se comptent sur les jours où il a vraiment vendu, une semaine au moins
        $first = $this->em->createQuery('SELECT MIN(c.businessDate) FROM App\Entity\CashClosure c WHERE c.cafe = :cafe AND c.status = :v')
            ->setParameter('cafe', $cafe)->setParameter('v', \App\Enum\DocumentStatus::Validated)->getSingleScalarResult();
        $days = null === $first ? $matrix['days'] : max(7, min($matrix['days'], (int) (new \DateTimeImmutable((string) $first))->diff($today)->days + 1));
        $weeks = $days / 7;

        // 1. Prix : le gros vendeur peu rentable qui rapporterait le plus avec une petite hausse
        $best = null;
        foreach ($matrix['articles'] as $r) {
            if ('plowhorse' !== $r['class']) {
                continue;
            }
            $article = $this->em->find(Article::class, $r['articleId']);
            if (!$article instanceof Article || $article->getSalePrice() <= 0) {
                continue;
            }
            $price = $article->getSalePrice();
            $newPrice = (int) (ceil($price * 1.05 / self::PRICE_STEP) * self::PRICE_STEP);
            if ($newPrice > $price * (1 + self::MAX_RAISE)) {
                $newPrice = $price + self::PRICE_STEP;
            }
            $deltaHt = (int) round(($newPrice - $price) * 100 / (100 + $article->getVatRate()));
            $perWeek = $r['quantitySold'] / $weeks;
            $gain = (int) round($perWeek * $deltaHt);
            if ($gain > 0 && (null === $best || $gain > $best['gain'])) {
                $newCost = $r['priceExclTax'] + $deltaHt > 0 ? round($r['recipeCost'] / ($r['priceExclTax'] + $deltaHt) * 100, 1) : null;
                $best = [
                    'key' => 'price:'.$r['articleId'], 'kind' => 'price', 'gain' => $gain, 'articleId' => $r['articleId'],
                    'title' => sprintf('Passer %s de %s à %s', $r['article'], self::dt($price), self::dt($newPrice)),
                    'why' => 'Il se vend bien mais rapporte peu par vente. Une petite hausse passe souvent inaperçue.',
                    'basis' => array_values(array_filter([
                        ['label' => sprintf('Vendus en %d jours', $days), 'value' => sprintf('%d (≈ %s par semaine)', $r['quantitySold'], self::count($perWeek))],
                        ['label' => 'Prix actuel', 'value' => self::dt($price)],
                        ['label' => 'Coût matière par vente', 'value' => self::dt((int) $r['recipeCost'])],
                        ['label' => 'Marge par vente', 'value' => self::dt((int) $r['margin'])],
                        ['label' => sprintf('Marge moyenne « %s »', $r['family']), 'value' => self::dt((int) $r['familyAverageMargin'])],
                        null !== $newCost ? ['label' => 'Coût matière au nouveau prix', 'value' => self::pct($newCost).' % du prix'] : null,
                        ['label' => 'Calcul du gain', 'value' => sprintf('%s ventes × %s de plus (hors TVA)', self::count($perWeek), self::dt($deltaHt))],
                    ])),
                    'action' => ['screen' => 'catalog', 'label' => 'Changer le prix'],
                ];
            }
        }
        if (null !== $best) {
            $decisions[] = $best;
        }

        // 2. Carte : le produit rentable mais peu vendu qui rapporterait le plus mis en avant
        $best = null;
        foreach ($matrix['articles'] as $r) {
            if ('puzzle' !== $r['class'] || $r['margin'] <= 0) {
                continue;
            }
            $perWeek = $r['quantitySold'] / $weeks;
            $gain = (int) round(max(1, $perWeek * self::PROMOTE_LIFT) * $r['margin']);
            if (null === $best || $gain > $best['gain']) {
                $best = [
                    'key' => 'menu:'.$r['articleId'], 'kind' => 'menu', 'gain' => $gain, 'articleId' => $r['articleId'],
                    'title' => sprintf('Mettre en avant %s', $r['article']),
                    'why' => 'Il rapporte bien mais se vend peu. Mettez-le en avant et demandez à l\'équipe de le proposer.',
                    'basis' => [
                        ['label' => 'Marge par vente', 'value' => self::dt((int) $r['margin'])],
                        ['label' => sprintf('Marge moyenne « %s »', $r['family']), 'value' => self::dt((int) $r['familyAverageMargin'])],
                        ['label' => 'Ventes par semaine', 'value' => self::count($perWeek)],
                        ['label' => 'Calcul du gain', 'value' => sprintf('1 vente de plus sur 4 (au moins 1) × %s', self::dt((int) $r['margin']))],
                    ],
                    'action' => ['screen' => 'menu', 'label' => 'Ouvrir les articles et prix'],
                ];
            }
        }
        if (null !== $best) {
            $decisions[] = $best;
        }

        // 3. Fuite : le produit qui disparaît le plus, ou l'argent qui manque en caisse, sur 4 semaines
        if ($withLeaks) {
            $leak = $this->leaks->estimate($cafe, $today->modify('-27 days'), $today);
            $top = $leak['leaks'][0] ?? null;
            if (null !== $top && $top['gapValue'] > 0 && $top['gapValue'] >= $leak['money']) {
                $decisions[] = [
                    'key' => 'leak:'.$top['productId'], 'kind' => 'leak', 'gain' => intdiv((int) $top['gapValue'], 4),
                    'title' => sprintf('Surveiller %s', $top['product']),
                    'why' => 'Il manque sans explication (casse, vente non comptée ou vol). Comptez-le à chaque fin de service cette semaine.',
                    'basis' => [
                        ['label' => 'Manquant sur 4 semaines', 'value' => sprintf('%s %s', self::count((float) $top['gap']), $top['unit'])],
                        ['label' => 'Valeur', 'value' => self::dt((int) $top['gapValue'])],
                        ['label' => 'Calcul du gain', 'value' => 'valeur ÷ 4 semaines'],
                    ],
                    'action' => ['screen' => 'leaks', 'label' => 'Voir l\'anti-fuite'],
                ];
            } elseif ($leak['money'] > 0) {
                $decisions[] = [
                    'key' => 'leak:cash', 'kind' => 'leak', 'gain' => intdiv((int) $leak['money'], 4),
                    'title' => 'Vérifier la caisse à chaque fin de service',
                    'why' => 'Il manque de l\'argent dans le tiroir par rapport aux ventes. Comptez la caisse avec la personne de service.',
                    'basis' => [
                        ['label' => 'Manque de caisse sur 4 semaines', 'value' => self::dt((int) $leak['money'])],
                        ['label' => 'Calcul du gain', 'value' => 'manque ÷ 4 semaines'],
                    ],
                    'action' => ['screen' => 'leaks', 'label' => 'Voir l\'anti-fuite'],
                ];
            }
        }

        // 4. Charge : la plus forte hausse des 2 derniers mois par rapport aux 4 mois d'avant (hors salaires).
        // Par périodes de 2 mois : les factures STEG et SONEDE arrivent un mois sur deux, sans fausse hausse.
        // Seuls les mois où l'établissement existait comptent dans la moyenne.
        $last = Period::month($today->modify('first day of last month')->format('Y-m'));
        $amounts = static fn (array $s) => array_column(array_filter($s['overhead'], static fn ($o) => 'Salaires' !== $o['category']), 'amount', 'category');
        $started = $cafe->getCreatedAt()->modify('first day of this month')->setTime(0, 0);
        $now = [];
        $p = $last;
        for ($i = 0; $i < 2; ++$i, $p = $p->previous()) {
            foreach ($amounts($this->report->incomeStatement($cafe, $p)) as $c => $a) {
                $now[$c] = ($now[$c] ?? 0) + $a;
            }
        }
        $before = [];
        $months = 0;
        for ($i = 0; $i < 4; ++$i, $p = $p->previous()) {
            if ($p->from < $started) {
                break;
            }
            ++$months;
            foreach ($amounts($this->report->incomeStatement($cafe, $p)) as $c => $a) {
                $before[$c] = ($before[$c] ?? 0) + $a;
            }
        }
        $best = null;
        foreach ($months >= 2 ? $now : [] as $category => $amount) {
            // Moyenne ramenée à 2 mois, puis la hausse ramenée à 1 mois
            $average = intdiv(($before[$category] ?? 0) * 2, $months);
            $rise = intdiv($amount - $average, 2);
            if ($average > 0 && $rise >= self::CHARGE_MIN && $rise * 2 >= $average * self::CHARGE_RISE && (null === $best || $rise > $best['rise'])) {
                $best = ['rise' => $rise, 'category' => $category, 'amount' => intdiv($amount, 2), 'average' => intdiv($average, 2)];
            }
        }
        if (null !== $best) {
            $decisions[] = [
                'key' => 'charge:'.$best['category'], 'kind' => 'charge', 'gain' => (int) round($best['rise'] * 12 / 52),
                'title' => sprintf('Vérifier la charge « %s »', $best['category']),
                'why' => 'Elle a nettement augmenté. Vérifiez la facture : une erreur, ou un tarif à renégocier.',
                'basis' => [
                    ['label' => 'Par mois, les 2 derniers mois', 'value' => self::dt($best['amount'])],
                    ['label' => 'Par mois, les mois d\'avant', 'value' => self::dt($best['average'])],
                    ['label' => 'Hausse', 'value' => self::dt($best['rise'])],
                    ['label' => 'Calcul du gain', 'value' => 'hausse × 12 mois ÷ 52 semaines'],
                ],
                'action' => ['screen' => 'expenses', 'label' => 'Voir les dépenses'],
            ];
        }

        usort($decisions, static fn ($a, $b) => $b['gain'] <=> $a['gain']);
        // Une décision répondue n'est plus proposée de la semaine
        $week = $today->format('o-\\WW');
        foreach ($decisions as &$d) {
            $d['key'] .= ':'.$week;
        }

        return [
            'decisions' => $decisions,
            'notice' => 'Gains estimés par semaine : des ordres de grandeur pour choisir quoi faire en premier. Les chiffres utilisés sont sous chaque proposition.',
        ];
    }

    private static function dt(int $millimes): string
    {
        return number_format($millimes / 1000, 3, ',', ' ').' DT';
    }

    private static function count(float $n): string
    {
        return $n >= 10 ? (string) (int) round($n) : str_replace('.', ',', (string) round($n, 1));
    }

    private static function pct(float $n): string
    {
        return str_replace('.', ',', (string) $n);
    }
}
