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
        $weeks = $matrix['days'] / 7;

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
                    'kind' => 'price', 'gain' => $gain, 'articleId' => $r['articleId'],
                    'title' => sprintf('Passer %s de %s à %s', $r['article'], self::dt($price), self::dt($newPrice)),
                    'why' => sprintf('Il se vend bien (%s par semaine) mais rapporte peu : %s de marge par vente, contre %s en moyenne pour sa famille.%s',
                        self::count($perWeek), self::dt($r['margin']), self::dt($r['familyAverageMargin']),
                        null !== $newCost ? sprintf(' Le coût matière passerait à %s %% du prix.', self::pct($newCost)) : ''),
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
                    'kind' => 'menu', 'gain' => $gain, 'articleId' => $r['articleId'],
                    'title' => sprintf('Mettre en avant %s', $r['article']),
                    'why' => sprintf('Il rapporte %s par vente (%s en moyenne pour sa famille) mais ne se vend que %s fois par semaine. En haut de la carte et proposé par l\'équipe, une vente de plus sur quatre rapporte ce montant.',
                        self::dt($r['margin']), self::dt($r['familyAverageMargin']), self::count($perWeek)),
                    'action' => ['screen' => 'menu', 'label' => 'Ouvrir la carte'],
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
                    'kind' => 'leak', 'gain' => intdiv((int) $top['gapValue'], 4),
                    'title' => sprintf('Surveiller %s', $top['product']),
                    'why' => sprintf('Sur 4 semaines, %s de %s manquent sans explication (casse, vente non comptée ou vol). Comptez-le à chaque fin de service cette semaine.',
                        self::dt((int) $top['gapValue']), $top['product']),
                    'action' => ['screen' => 'leaks', 'label' => 'Voir l\'anti-fuite'],
                ];
            } elseif ($leak['money'] > 0) {
                $decisions[] = [
                    'kind' => 'leak', 'gain' => intdiv((int) $leak['money'], 4),
                    'title' => 'Vérifier la caisse à chaque fin de service',
                    'why' => sprintf('Sur 4 semaines, il manque %s dans le tiroir par rapport aux ventes. Comptez la caisse avec la personne de service.', self::dt((int) $leak['money'])),
                    'action' => ['screen' => 'leaks', 'label' => 'Voir l\'anti-fuite'],
                ];
            }
        }

        // 4. Charge : la plus forte hausse du mois dernier par rapport aux 3 mois d'avant (hors salaires)
        $last = Period::month($today->modify('first day of last month')->format('Y-m'));
        $amounts = static fn (array $s) => array_column(array_filter($s['overhead'], static fn ($o) => 'Salaires' !== $o['category']), 'amount', 'category');
        $now = $amounts($this->report->incomeStatement($cafe, $last));
        $before = [];
        $p = $last;
        for ($i = 0; $i < 3; ++$i) {
            $p = $p->previous();
            foreach ($amounts($this->report->incomeStatement($cafe, $p)) as $c => $a) {
                $before[$c] = ($before[$c] ?? 0) + $a;
            }
        }
        $best = null;
        foreach ($now as $category => $amount) {
            $average = intdiv($before[$category] ?? 0, 3);
            $rise = $amount - $average;
            if ($average > 0 && $rise >= self::CHARGE_MIN && $rise >= $average * self::CHARGE_RISE && (null === $best || $rise > $best['rise'])) {
                $best = ['rise' => $rise, 'category' => $category, 'amount' => $amount, 'average' => $average];
            }
        }
        if (null !== $best) {
            $decisions[] = [
                'kind' => 'charge', 'gain' => (int) round($best['rise'] * 12 / 52),
                'title' => sprintf('Vérifier la charge « %s »', $best['category']),
                'why' => sprintf('%s le mois dernier, contre %s en moyenne les 3 mois d\'avant. Vérifiez la facture, une erreur ou une hausse de tarif à négocier.',
                    self::dt($best['amount']), self::dt($best['average'])),
                'action' => ['screen' => 'expenses', 'label' => 'Voir les dépenses'],
            ];
        }

        usort($decisions, static fn ($a, $b) => $b['gain'] <=> $a['gain']);

        return [
            'decisions' => array_slice($decisions, 0, 3),
            'notice' => 'Gains estimés par semaine, d\'après vos ventes des 90 derniers jours, l\'anti-fuite des 4 dernières semaines et vos charges. Ce sont des ordres de grandeur pour choisir quoi faire en premier.',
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
