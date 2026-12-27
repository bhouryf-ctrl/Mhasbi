<?php

namespace App\Service\Summary;

use App\Entity\Cafe;
use App\Entity\CashClosure;
use App\Entity\Invoice;
use App\Entity\Shift;
use App\Entity\StockMovement;
use App\Enum\DocumentStatus;
use App\Enum\MovementType;
use App\Enum\Unit;
use App\Service\Money;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Résumé d'une journée pour le propriétaire : ventes et caisse, pertes, factures reçues,
 * documents en attente et équipe du lendemain. Sert à l'écran « Résumé du jour »,
 * au partage WhatsApp et à l'e-mail du soir.
 */
final class DailySummary
{
    private const DAYS = ['', 'lundi', 'mardi', 'mercredi', 'jeudi', 'vendredi', 'samedi', 'dimanche'];
    private const MONTHS = ['', 'janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre'];

    public function __construct(
        private readonly EntityManagerInterface $em,
        private readonly \App\Service\Leak\LeakAnalyzer $leaks,
        private readonly ?\App\Service\Hr\ContractAlerts $contracts = null,
    ) {
    }

    /** @return array<string, mixed> */
    public function build(Cafe $cafe, \DateTimeImmutable $day): array
    {
        $day = $day->setTime(0, 0);
        $next = $day->modify('+1 day');

        $closures = $this->em->getRepository(CashClosure::class)->findBy(['cafe' => $cafe, 'businessDate' => $day], ['register' => 'ASC']);
        // Un ticket qui vérifie le comptage n'est pas une vente de plus
        $closures = array_values(array_filter($closures, static fn (CashClosure $c) => !$c->isCheck()));
        $closureRows = array_map(static fn (CashClosure $c) => [
            'id' => $c->getId(),
            'register' => $c->getRegister(),
            'status' => $c->getStatus()->value,
            'totalCollected' => $c->getTotalCollected(),
            'cashGap' => $c->getCashGap(),
            'countedBy' => $c->getCountedBy()?->getDisplayName(),
            'tableOrders' => \App\Service\Orders\ExpressOrders::REGISTER === $c->getRegister(),
        ], $closures);
        $gaps = array_filter(array_column($closureRows, 'cashGap'), static fn ($g) => null !== $g);

        /** @var list<StockMovement> $losses */
        $losses = $this->em->createQueryBuilder()
            ->select('m', 'p')->from(StockMovement::class, 'm')->join('m.product', 'p')
            ->where('p.cafe = :cafe AND m.type = :loss AND m.cancelled = false AND m.occurredOn >= :a AND m.occurredOn < :b')
            ->setParameter('cafe', $cafe)
            ->setParameter('loss', MovementType::Loss)
            ->setParameter('a', $day)
            ->setParameter('b', $next)
            ->orderBy('m.id')->getQuery()->getResult();

        /** @var list<Invoice> $invoices */
        $invoices = $this->em->createQueryBuilder()
            ->select('i')->from(Invoice::class, 'i')
            ->where('i.cafe = :cafe AND i.createdAt >= :a AND i.createdAt < :b')
            ->setParameter('cafe', $cafe)
            ->setParameter('a', $day)
            ->setParameter('b', $next)
            ->orderBy('i.id')->getQuery()->getResult();

        /** @var list<Shift> $tomorrow */
        $tomorrow = $this->em->createQueryBuilder()
            ->select('s', 'e')->from(Shift::class, 's')->join('s.employee', 'e')
            ->where('s.cafe = :cafe AND s.date = :d')
            ->setParameter('cafe', $cafe)
            ->setParameter('d', $next)
            ->orderBy('s.startMinute')->addOrderBy('e.name')->getQuery()->getResult();

        $summary = [
            'date' => $day->format('Y-m-d'),
            'cafe' => $cafe->getName(),
            'revenue' => array_sum(array_map(static fn (CashClosure $c) => $c->getNetCollected() ?? 0, $closures)),
            'closures' => $closureRows,
            'cashGap' => [] === $gaps ? null : array_sum($gaps),
            'losses' => array_map(static fn (StockMovement $m) => [
                'product' => $m->getProduct()->getName(),
                'quantity' => self::quantity(abs($m->getQuantity()), $m->getProduct()->getUnit()),
                'value' => abs($m->getValue()),
                'reason' => $m->getReason(),
            ], $losses),
            'lossesValue' => array_sum(array_map(static fn (StockMovement $m) => abs($m->getValue()), $losses)),
            'invoices' => array_map(static fn (Invoice $i) => [
                'id' => $i->getId(),
                'supplier' => $i->getSupplier()?->getName(),
                'totalInclTax' => $i->getTotalInclTax(),
                'status' => $i->getStatus()->value,
            ], $invoices),
            'invoicesTotal' => array_sum(array_map(static fn (Invoice $i) => $i->getTotalInclTax() ?? 0, $invoices)),
            'toVerify' => $this->countToVerify(Invoice::class, $cafe) + $this->countToVerify(CashClosure::class, $cafe),
            'tomorrow' => array_map(static fn (Shift $s) => [
                'employee' => $s->getEmployee()->getName(),
                'start' => sprintf('%02d:%02d', intdiv($s->getStartMinute(), 60), $s->getStartMinute() % 60),
                'end' => sprintf('%02d:%02d', intdiv($s->getEndMinute(), 60), $s->getEndMinute() % 60),
            ], $tomorrow),
        ];
        // Contrôle anti-fuite (formule Pro et plus) : stock non expliqué + argent manquant de la journée
        $summary['leak'] = null;
        if ($cafe->hasFeature(\App\Enum\Feature::LeakControl)) {
            $e = $this->leaks->estimate($cafe, $day, $day);
            $summary['leak'] = [
                'total' => $e['total'],
                'stock' => $e['stock'],
                'money' => $e['money'],
                'products' => array_map(static fn ($p) => ['productId' => $p['productId'], 'product' => $p['product'], 'gapValue' => $p['gapValue'], 'gapPct' => $p['gapPct']], array_slice($e['leaks'], 0, 3)),
                'counted' => \count(array_filter($e['analysis']['rows'], static fn ($r) => null === $r['incomplete'])),
            ];
        }
        $summary['contractsEnding'] = null === $this->contracts ? [] : $this->contracts->ending($cafe, $next);
        $summary['text'] = self::text($summary, $day);

        return $summary;
    }

    /** Texte prêt à envoyer (WhatsApp, e-mail). */
    private static function text(array $s, \DateTimeImmutable $day): string
    {
        $lines = [sprintf('📊 %s – %s', $s['cafe'], self::longDate($day)), ''];

        if ([] === $s['closures']) {
            $lines[] = '💰 Ventes : aucune clôture de caisse envoyée.';
        } else {
            $lines[] = '💰 Ventes : '.Money::format($s['revenue']);
            foreach ($s['closures'] as $c) {
                if ($c['tableOrders']) {
                    $lines[] = sprintf('   Commandes à table : %s', Money::format($c['totalCollected'] ?? 0));
                    continue;
                }
                $gap = null === $c['cashGap'] ? 'caisse non comptée' : (0 === $c['cashGap'] ? 'caisse juste' : 'écart '.($c['cashGap'] > 0 ? '+' : '').Money::format($c['cashGap']));
                $lines[] = sprintf('   Caisse %s : %s · %s%s', $c['register'], Money::format($c['totalCollected'] ?? 0), $gap, $c['countedBy'] ? ' ('.$c['countedBy'].')' : '');
            }
        }
        if (null !== $s['cashGap'] && 0 !== $s['cashGap']) {
            $lines[] = '⚠️ Écart de caisse total : '.($s['cashGap'] > 0 ? '+' : '').Money::format($s['cashGap']);
        }

        $lines[] = [] === $s['losses']
            ? '🗑️ Pertes : aucune'
            : '🗑️ Pertes : '.Money::format($s['lossesValue']).' ('.implode(', ', array_map(static fn ($l) => $l['quantity'].' '.$l['product'], $s['losses'])).')';

        if (null !== ($s['leak'] ?? null) && ($s['leak']['counted'] > 0 || $s['leak']['money'] > 0)) {
            $lines[] = sprintf('🛡️ Fuite estimée du jour : %s (stock %s · argent %s)%s', Money::format($s['leak']['total']), Money::format($s['leak']['stock']), Money::format($s['leak']['money']),
                [] === $s['leak']['products'] ? '' : ' – '.implode(', ', array_column($s['leak']['products'], 'product')));
        }

        $lines[] = [] === $s['invoices']
            ? '🧾 Factures reçues : aucune'
            : sprintf('🧾 Factures reçues : %d, %s (%s)', \count($s['invoices']), Money::format($s['invoicesTotal']),
                implode(', ', array_unique(array_filter(array_column($s['invoices'], 'supplier')))) ?: 'fournisseur à vérifier');

        if ($s['toVerify'] > 0) {
            $lines[] = sprintf('📌 %d document%s à vérifier dans Mhasbi', $s['toVerify'], $s['toVerify'] > 1 ? 's' : '');
        }
        if ([] !== $s['tomorrow']) {
            $lines[] = '';
            $lines[] = '👥 Demain : '.implode(', ', array_map(static fn ($t) => sprintf('%s %s–%s', $t['employee'], $t['start'], $t['end']), $s['tomorrow']));
        }

        // Rappel à 30, 15 et 7 jours, puis chaque jour la dernière semaine et après la fin
        foreach (array_filter($s['contractsEnding'] ?? [], static fn ($c) => $c['daysLeft'] <= 7 || \in_array($c['daysLeft'], [15, 30], true)) as $c) {
            $lines[] = $c['daysLeft'] >= 0
                ? sprintf('📝 Contrat de %s : fin le %s (dans %d jour%s). À prolonger ?', $c['name'], (new \DateTimeImmutable($c['contractEnd']))->format('d/m'), $c['daysLeft'], $c['daysLeft'] > 1 ? 's' : '')
                : sprintf('📝 Contrat de %s terminé le %s : à prolonger ou à clôturer.', $c['name'], (new \DateTimeImmutable($c['contractEnd']))->format('d/m'));
        }

        return implode("\n", $lines);
    }

    public static function longDate(\DateTimeImmutable $day): string
    {
        return sprintf('%s %d %s', self::DAYS[(int) $day->format('N')], (int) $day->format('j'), self::MONTHS[(int) $day->format('n')]);
    }

    private function countToVerify(string $class, Cafe $cafe): int
    {
        return $this->em->getRepository($class)->count(['cafe' => $cafe, 'status' => DocumentStatus::ToVerify]);
    }

    private static function quantity(int $quantity, Unit $unit): string
    {
        return match ($unit) {
            Unit::Gram => $quantity >= 1000 ? rtrim(rtrim(number_format($quantity / 1000, 2, ',', ''), '0'), ',').' kg' : $quantity.' g',
            Unit::Milliliter => $quantity >= 1000 ? rtrim(rtrim(number_format($quantity / 1000, 2, ',', ''), '0'), ',').' L' : $quantity.' ml',
            Unit::Piece => $quantity.' ×',
        };
    }
}
