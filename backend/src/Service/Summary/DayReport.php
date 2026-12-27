<?php

namespace App\Service\Summary;

use App\Entity\Article;
use App\Entity\Cafe;
use App\Entity\CashClosure;
use App\Entity\Expense;
use App\Entity\Invoice;
use App\Entity\SaleLine;
use App\Enum\DocumentStatus;
use Doctrine\ORM\EntityManagerInterface;

/**
 * « Ma journée » : ce qui a été vendu (par article) et dépensé (charges et factures fournisseurs)
 * un jour donné, avec les totaux de la semaine pour naviguer d'un jour à l'autre.
 */
final class DayReport
{
    public function __construct(
        private readonly EntityManagerInterface $em,
        private readonly \App\Service\Leak\LeakAnalyzer $leaks,
        private readonly \App\Service\Register\DayState $state,
    ) {
    }

    /** @return array<string, mixed> */
    public function build(Cafe $cafe, \DateTimeImmutable $day): array
    {
        $day = $day->setTime(0, 0);

        // Une vente pas encore vérifiée n'entre dans aucun total : son montant lu peut être faux (même règle que l'accueil et les factures)
        $read = $this->closures($cafe, $day, $day);
        $closures = array_values(array_filter($read, static fn (CashClosure $c) => $c->isValidated()));
        $waiting = array_filter($read, static fn (CashClosure $c) => !$c->isValidated());
        $articles = [];
        $unmatched = [];
        foreach ($closures as $closure) {
            /** @var SaleLine $line */
            foreach ($closure->getLines() as $line) {
                $article = $line->getArticle();
                $amount = $line->getAmount() ?? ($article ? $article->getSalePrice() * $line->getQuantity() : 0);
                if (null === $article) {
                    $key = mb_strtolower($line->getLabel());
                    $unmatched[$key] ??= ['label' => $line->getLabel(), 'quantity' => 0, 'amount' => 0];
                    $unmatched[$key]['quantity'] += $line->getQuantity();
                    $unmatched[$key]['amount'] += $amount;
                    continue;
                }
                $articles[$article->getId()] ??= self::article($article);
                $articles[$article->getId()]['quantity'] += $line->getQuantity();
                $articles[$article->getId()]['amount'] += $amount;
            }
        }
        $articles = array_values($articles);
        usort($articles, static fn ($a, $b) => [$b['amount'], $b['quantity']] <=> [$a['amount'], $a['quantity']]);
        $revenue = array_sum(array_map(static fn (CashClosure $c) => $c->getNetCollected() ?? 0, $closures));
        // Couverts : seulement les caisses où ils sont indiqués, et le ticket moyen sur ces caisses-là
        $covered = array_filter($closures, static fn (CashClosure $c) => null !== $c->getCovers());
        $covers = [] === $covered ? null : array_sum(array_map(static fn (CashClosure $c) => $c->getCovers(), $covered));
        $coveredRevenue = array_sum(array_map(static fn (CashClosure $c) => $c->getNetCollected() ?? 0, $covered));
        $soldTotal = array_sum(array_column($articles, 'amount')) + array_sum(array_column($unmatched, 'amount'));
        foreach ($articles as &$a) {
            $a['share'] = $soldTotal > 0 ? round($a['amount'] / $soldTotal, 3) : 0;
        }
        unset($a);

        $expenses = [];
        foreach ($this->expenses($cafe, $day, $day) as $e) {
            $expenses[] = [
                'type' => 'expense',
                'id' => $e->getId(),
                'label' => $e->getLabel(),
                'category' => $e->getCategory()->getName(),
                'amount' => $e->getAmountInclTax(),
            ];
        }
        foreach ($this->invoices($cafe, $day, $day) as $i) {
            $expenses[] = [
                'type' => 'invoice',
                'id' => $i->getId(),
                'label' => $i->getSupplier()?->getName() ?? $i->getReadSupplierName() ?? 'Facture fournisseur',
                'category' => $i->isOverhead() ? ($i->getCategory()?->getName() ?? 'Autres charges') : 'Achats de marchandises',
                'amount' => $i->getTotalInclTax() ?? 0,
                'number' => $i->getNumber(),
                'toVerify' => DocumentStatus::Validated !== $i->getStatus(),
            ];
        }
        usort($expenses, static fn ($a, $b) => $b['amount'] <=> $a['amount']);
        // Une facture pas encore vérifiée est listée à part : son montant lu peut être faux ou en double
        $checked = array_filter($expenses, static fn ($e) => !($e['toVerify'] ?? false));
        $spent = array_sum(array_column($checked, 'amount'));
        $pending = array_sum(array_column($expenses, 'amount')) - $spent;

        // Argent sorti de la caisse (charges) et achats reçus sur facture, souvent payés plus tard : séparés
        $cashOut = array_sum(array_map(static fn ($e) => $e['amount'], array_filter($checked, static fn ($e) => 'expense' === $e['type'])));
        $purchases = $spent - $cashOut;
        // Commandes à table : regroupées dans une vente du jour à part, qui ne remplace pas la fermeture de la caisse
        $tableOrders = array_filter($closures, static fn (CashClosure $c) => \App\Service\Orders\ExpressOrders::REGISTER === $c->getRegister());

        // Dépenses par catégorie, pour le résumé
        $byCategory = [];
        foreach ($checked as $e) {
            $byCategory[$e['category']] = ($byCategory[$e['category']] ?? 0) + $e['amount'];
        }
        arsort($byCategory);

        return [
            'date' => $day->format('Y-m-d'),
            'revenue' => $revenue,
            'partnerDiscounts' => array_sum(array_map(static fn (CashClosure $c) => $c->getPartnerDiscount(), $closures)),
            'spent' => $spent,
            'pendingSpent' => $pending,
            'cashOut' => $cashOut,
            'cashOutCount' => \count(array_filter($checked, static fn ($e) => 'expense' === $e['type'])),
            'purchases' => $purchases,
            'balance' => $revenue - $cashOut,
            'tableOrders' => array_sum(array_map(static fn (CashClosure $c) => $c->getNetCollected() ?? 0, $tableOrders)),
            'covers' => $covers,
            'averageTicket' => null === $covers ? null : intdiv($coveredRevenue, $covers),
            'itemsSold' => array_sum(array_column($articles, 'quantity')) + array_sum(array_column($unmatched, 'quantity')),
            'closures' => \count($read) - \count($tableOrders),
            'pendingRevenue' => array_sum(array_map(static fn (CashClosure $c) => $c->getNetCollected() ?? 0, $waiting)),
            'closuresToVerify' => \count($waiting),
            'drawersToCount' => \count(array_filter(\App\Service\Register\ServiceDrawer::drawers($read), static fn (CashClosure $c) => null === $c->getCountedCash())),
            'articles' => $articles,
            'unmatched' => array_values($unmatched),
            'expenses' => $expenses,
            'expensesByCategory' => array_map(static fn ($k, $v) => ['category' => $k, 'amount' => $v], array_keys($byCategory), $byCategory),
            'week' => $this->week($cafe, $day),
            'services' => $this->state->services($cafe, $day, $sold = $this->state->closures($cafe, $day), true),
            'drawers' => $this->state->drawers($cafe, $day, $sold),
            'closing' => \App\Service\Register\DayState::view($this->state->closing($cafe, $day)),
            'recent' => $this->recent($cafe, $day),
            'leak' => $this->leak($cafe, $day),
        ];
    }

    /** Fuite estimée du jour (contrôle anti-fuite, formule Pro et plus) ; null hors formule. */
    private function leak(Cafe $cafe, \DateTimeImmutable $day): ?array
    {
        if (!$cafe->hasFeature(\App\Enum\Feature::LeakControl)) {
            return null;
        }
        $e = $this->leaks->estimate($cafe, $day, $day);

        return [
            'total' => $e['total'],
            'stock' => $e['stock'],
            'money' => $e['money'],
            'products' => array_map(static fn ($p) => ['productId' => $p['productId'], 'product' => $p['product'], 'gapValue' => $p['gapValue'], 'gapPct' => $p['gapPct']], array_slice($e['leaks'], 0, 3)),
            'counted' => \count(array_filter($e['analysis']['rows'], static fn ($r) => null === $r['incomplete'])),
        ];
    }

    /** Lundi → dimanche de la semaine du jour : ventes et dépenses de chaque jour. */
    private function week(Cafe $cafe, \DateTimeImmutable $day): array
    {
        $monday = $day->modify('-'.((int) $day->format('N') - 1).' days');
        $sunday = $monday->modify('+6 days');
        $days = [];
        for ($d = $monday; $d <= $sunday; $d = $d->modify('+1 day')) {
            $days[$d->format('Y-m-d')] = ['date' => $d->format('Y-m-d'), 'revenue' => 0, 'spent' => 0];
        }
        foreach ($this->closures($cafe, $monday, $sunday) as $c) {
            if (!$c->isValidated()) {
                continue;
            }
            $days[$c->getBusinessDate()->format('Y-m-d')]['revenue'] += $c->getNetCollected() ?? 0;
        }
        foreach ($this->expenses($cafe, $monday, $sunday) as $e) {
            $days[$e->getIncurredOn()->format('Y-m-d')]['spent'] += $e->getAmountInclTax();
        }
        foreach ($this->invoices($cafe, $monday, $sunday) as $i) {
            if (DocumentStatus::Validated !== $i->getStatus()) {
                continue;
            }
            $key = self::invoiceDay($i)->format('Y-m-d');
            if (isset($days[$key])) {
                $days[$key]['spent'] += $i->getTotalInclTax() ?? 0;
            }
        }

        return array_values($days);
    }

    /** Les sept derniers jours, celui demandé compris ; aujourd'hui en dernier quand il en fait partie. */
    private function recent(Cafe $cafe, \DateTimeImmutable $day): array
    {
        $today = $cafe->businessDay();
        $to = $day <= $today && $day > $today->modify('-7 days') ? $today : $day;
        $days = [];
        for ($d = $to->modify('-6 days'); $d <= $to; $d = $d->modify('+1 day')) {
            $days[$d->format('Y-m-d')] = 0;
        }
        foreach ($this->closures($cafe, $to->modify('-6 days'), $to) as $c) {
            if ($c->isValidated()) {
                $days[$c->getBusinessDate()->format('Y-m-d')] += $c->getNetCollected() ?? 0;
            }
        }

        return array_map(static fn ($k, $v) => ['date' => $k, 'revenue' => $v], array_keys($days), $days);
    }

    /** @return list<CashClosure> clôtures lues (vérifiées ou non) */
    private function closures(Cafe $cafe, \DateTimeImmutable $from, \DateTimeImmutable $to): array
    {
        return $this->em->createQueryBuilder()
            ->select('c')->from(CashClosure::class, 'c')
            ->where('c.cafe = :cafe AND c.businessDate BETWEEN :a AND :b AND c.status != :reading AND c.ticketCheck IS NULL')
            ->setParameter('cafe', $cafe)->setParameter('a', $from)->setParameter('b', $to)
            ->setParameter('reading', DocumentStatus::Reading)
            ->orderBy('c.register')->getQuery()->getResult();
    }

    /** @return list<Expense> */
    private function expenses(Cafe $cafe, \DateTimeImmutable $from, \DateTimeImmutable $to): array
    {
        return $this->em->createQueryBuilder()
            ->select('e', 'k')->from(Expense::class, 'e')->join('e.category', 'k')
            ->where('e.cafe = :cafe AND e.incurredOn BETWEEN :a AND :b')
            ->setParameter('cafe', $cafe)->setParameter('a', $from)->setParameter('b', $to)
            ->getQuery()->getResult();
    }

    /** @return list<Invoice> factures fournisseurs datées de la période (date de facture, sinon de réception) */
    private function invoices(Cafe $cafe, \DateTimeImmutable $from, \DateTimeImmutable $to): array
    {
        /** @var list<Invoice> $all */
        $all = $this->em->createQueryBuilder()
            ->select('i')->from(Invoice::class, 'i')
            ->where('i.cafe = :cafe AND i.status != :reading AND ((i.issuedOn BETWEEN :a AND :b) OR (i.issuedOn IS NULL AND i.createdAt >= :a AND i.createdAt < :end))')
            ->setParameter('cafe', $cafe)->setParameter('a', $from)->setParameter('b', $to)
            ->setParameter('end', $to->modify('+1 day'))
            ->setParameter('reading', DocumentStatus::Reading)
            ->getQuery()->getResult();

        return $all;
    }

    private static function invoiceDay(Invoice $i): \DateTimeImmutable
    {
        return ($i->getIssuedOn() ?? $i->getCreatedAt())->setTime(0, 0);
    }

    /** @return array<string, mixed> */
    private static function article(Article $a): array
    {
        return [
            'articleId' => $a->getId(),
            'name' => $a->getName(),
            'category' => $a->getCategory(),
            'salePrice' => $a->getSalePrice(),
            'hasPhoto' => null !== $a->getPhoto(),
            'quantity' => 0,
            'amount' => 0,
        ];
    }
}
