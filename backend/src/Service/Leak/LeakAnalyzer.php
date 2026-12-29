<?php

namespace App\Service\Leak;

use App\Entity\Cafe;
use App\Entity\CashClosure;
use App\Entity\PlanningRules;
use App\Entity\Product;
use App\Entity\Shift;
use App\Entity\StockCount;
use App\Entity\StockMovement;
use App\Enum\DocumentStatus;
use App\Enum\MovementType;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Rassemble les données déjà enregistrées pour le contrôle anti-fuite : ventes (déjà converties en
 * produits par les compositions), réceptions, pertes déclarées, comptages (passation, inventaire)
 * et écarts de caisse. Le calcul lui-même est dans LeakCalculator.
 */
final class LeakAnalyzer
{
    /** Recul pour trouver le comptage qui ouvre la première période. */
    private const LOOKBACK_DAYS = 45;
    private const DAY_SLOT = 900;

    public function __construct(private readonly EntityManagerInterface $em)
    {
    }

    /** @return list<array{label: string, start: string, end: string}> */
    public function services(Cafe $cafe): array
    {
        $rules = $this->em->getRepository(PlanningRules::class)->findOneBy(['cafe' => $cafe]) ?? new PlanningRules($cafe);

        return array_values(array_map(static fn (array $s) => ['label' => (string) $s['label'], 'start' => (string) $s['start'], 'end' => (string) $s['end']], $rules->getShifts()));
    }

    /**
     * Périodes (d'un comptage au suivant) qui se terminent entre $from et $to, avec le nom des produits.
     *
     * @return array{rows: list<array<string, mixed>>, products: array<int, Product>, money: list<array<string, mixed>>, services: list<string>, sold: array<int, array<string, int>>}
     */
    public function analyze(Cafe $cafe, \DateTimeImmutable $from, \DateTimeImmutable $to): array
    {
        $services = array_column($this->services($cafe), 'label');
        $slotOf = static function (?string $label) use ($services): ?int {
            if (null === $label) {
                return null;
            }
            foreach ($services as $i => $s) {
                if (mb_strtolower(trim($s)) === mb_strtolower(trim($label))) {
                    return ($i + 1) * 10;
                }
            }

            return null;
        };
        $serviceOfSlot = static fn (int $slot) => $slot > 0 && $slot < self::DAY_SLOT && 0 === $slot % 10 ? ($services[$slot / 10 - 1] ?? null) : null;
        $start = $from->modify('-'.self::LOOKBACK_DAYS.' days');

        $products = [];
        foreach ($this->em->getRepository(Product::class)->findBy(['cafe' => $cafe]) as $p) {
            $products[$p->getId()] = $p;
        }

        $events = [];
        $counts = [];
        $sold = [];
        /** @var list<StockMovement> $movements */
        $movements = $this->em->createQuery(
            'SELECT m, c FROM App\Entity\StockMovement m LEFT JOIN m.closure c WHERE m.cafe = :cafe AND m.cancelled = false AND m.occurredOn BETWEEN :start AND :to ORDER BY m.occurredOn ASC, m.id ASC'
        )->setParameter('cafe', $cafe)->setParameter('start', $start, 'date_immutable')->setParameter('to', $to, 'date_immutable')->getResult();
        foreach ($movements as $m) {
            $pid = $m->getProduct()->getId();
            $day = $m->getOccurredOn()->format('Y-m-d');
            $qty = $m->getQuantity();
            switch ($m->getType()) {
                case MovementType::Purchase:
                    $events[] = ['product' => $pid, 'day' => $day, 'slot' => 0, 'kind' => 'purchase', 'qty' => $qty];
                    break;
                case MovementType::Sale:
                    $sold[$pid][$day] = ($sold[$pid][$day] ?? 0) - $qty;
                    $events[] = ['product' => $pid, 'day' => $day, 'slot' => $slotOf($m->getClosure()?->getRegister()), 'kind' => 'sale', 'qty' => -$qty];
                    break;
                case MovementType::Loss:
                    $events[] = ['product' => $pid, 'day' => $day, 'slot' => $slotOf(self::serviceIn($m->getReason(), 'Casse')), 'kind' => 'loss', 'qty' => -$qty, 'reason' => $m->getReason()];
                    break;
                case MovementType::Inventory:
                case MovementType::Opening:
                    $slot = $slotOf(self::serviceIn($m->getReason(), 'Passation')) ?? self::DAY_SLOT;
                    $key = "$pid|$day|$slot";
                    $counts[$key] ??= ['product' => $pid, 'day' => $day, 'slot' => $slot, 'kind' => 'count', 'qty' => null, 'adjustment' => 0, 'service' => $serviceOfSlot($slot), 'value' => 0];
                    $counts[$key]['adjustment'] += $qty;
                    $counts[$key]['value'] += $m->getValue();
                    break;
            }
        }
        /** @var list<StockCount> $stockCounts */
        $stockCounts = $this->em->createQuery(
            'SELECT s FROM App\Entity\StockCount s WHERE s.cafe = :cafe AND s.cancelled = false AND s.countedOn BETWEEN :start AND :to ORDER BY s.countedOn ASC, s.id ASC'
        )->setParameter('cafe', $cafe)->setParameter('start', $start, 'date_immutable')->setParameter('to', $to, 'date_immutable')->getResult();
        foreach ($stockCounts as $s) {
            $pid = $s->getProduct()->getId();
            $day = $s->getCountedOn()->format('Y-m-d');
            $slot = $slotOf($s->getService()) ?? self::DAY_SLOT;
            $key = "$pid|$day|$slot";
            if (!isset($counts[$key])) {
                // Comptage sans écart : aucun ajustement n'a été enregistré
                $counts[$key] = ['product' => $pid, 'day' => $day, 'slot' => $slot, 'kind' => 'count', 'qty' => null, 'adjustment' => $s->getCounted() - $s->getExpected(), 'service' => $serviceOfSlot($slot), 'value' => 0];
            }
            $counts[$key]['qty'] = $s->getCounted();
        }
        foreach ($counts as $c) {
            if (0 !== $c['adjustment'] && 0 !== $c['value']) {
                $c['unitCost'] = abs($c['value'] / $c['adjustment']);
            }
            unset($c['value']);
            $events[] = $c;
        }

        // Articles vendus sans composition : leurs ingrédients ne sortent pas du stock
        $uncomposed = [];
        $money = [];
        $this->em->getRepository(\App\Entity\Article::class)->warmUp($cafe);
        /** @var list<CashClosure> $closures */
        $closures = $this->em->createQuery(
            'SELECT c, l FROM App\Entity\CashClosure c LEFT JOIN c.lines l WHERE c.cafe = :cafe AND c.status = :validated AND c.ticketCheck IS NULL AND c.businessDate BETWEEN :start AND :to ORDER BY c.businessDate ASC, c.id ASC'
        )->setParameter('cafe', $cafe)->setParameter('validated', DocumentStatus::Validated)->setParameter('start', $start, 'date_immutable')->setParameter('to', $to, 'date_immutable')->getResult();
        foreach ($closures as $closure) {
            $day = $closure->getBusinessDate()?->format('Y-m-d');
            if (null === $day) {
                continue;
            }
            $slot = $slotOf($closure->getRegister());
            foreach ($closure->getLines() as $line) {
                if ($line->getQuantity() > 0 && !($line->getArticle()?->hasRecipe() ?? false)) {
                    $uncomposed[] = ['day' => $day, 'slot' => $slot, 'article' => $line->getArticle()?->getName() ?? $line->getLabel()];
                }
            }
            if ($day >= $from->format('Y-m-d') && null !== $closure->getCashGap()) {
                $money[] = [
                    'closureId' => $closure->getId(),
                    'day' => $day,
                    'service' => null !== $slot ? $serviceOfSlot($slot) : null,
                    'register' => $closure->getRegister(),
                    'expected' => $closure->getExpectedCash(),
                    'counted' => $closure->getCountedSalesCash(),
                    'gap' => $closure->getCashGap(),
                    // Argent non expliqué : ce qui manque dans le tiroir (un surplus n'efface pas une fuite)
                    'missing' => max(0, -$closure->getCashGap()),
                ];
            }
        }

        $tolerances = [];
        $unitCosts = [];
        foreach ($products as $id => $p) {
            $tolerances[$id] = $p->getLeakTolerance();
            $unitCosts[$id] = $p->getAverageCost() > 0 ? $p->getAverageCost() : $p->getLastCost();
        }
        $rows = [];
        $fromDay = $from->format('Y-m-d');
        foreach (LeakCalculator::intervals(LeakCalculator::consolidate($events, self::DAY_SLOT), $tolerances, $unitCosts, $uncomposed) as $r) {
            if ($r['day'] < $fromDay || !isset($products[$r['product']])) {
                continue;
            }
            $p = $products[$r['product']];
            $r['service'] = $serviceOfSlot($r['slot']);
            $r['productName'] = $p->getName();
            $r['unit'] = $p->getUnit()->value;
            $r['tolerance'] = $p->getLeakTolerance();
            $rows[] = $r;
        }

        return ['rows' => $rows, 'products' => $products, 'money' => $money, 'services' => $services, 'sold' => $sold];
    }

    /**
     * Totaux par produit, du plus grand écart (en DT) au plus petit.
     *
     * @param list<array<string, mixed>> $rows
     *
     * @return list<array<string, mixed>>
     */
    public static function byProduct(array $rows): array
    {
        $groups = [];
        foreach ($rows as $r) {
            $groups[$r['product']][] = $r;
        }
        $out = [];
        foreach ($groups as $pid => $list) {
            $first = $list[0];
            $out[] = ['productId' => $pid, 'product' => $first['productName'], 'unit' => $first['unit'], 'tolerance' => $first['tolerance'], 'periods' => \count($list)]
                + LeakCalculator::total($list, $first['tolerance']) + ['equation' => LeakCalculator::equation($list)];
        }
        usort($out, static fn ($a, $b) => [$b['gapValue'], $b['gap']] <=> [$a['gapValue'], $a['gap']]);

        return $out;
    }

    /**
     * Fuite estimée d'une période : stock (écarts non expliqués des produits, en DT) et argent (manques de caisse).
     *
     * @return array{stock: int, money: int, total: int, leaks: list<array<string, mixed>>, products: list<array<string, mixed>>, analysis: array<string, mixed>}
     */
    public function estimate(Cafe $cafe, \DateTimeImmutable $from, \DateTimeImmutable $to): array
    {
        $analysis = $this->analyze($cafe, $from, $to);
        $products = self::byProduct($analysis['rows']);
        $stock = array_sum(array_map(static fn ($p) => max(0, $p['gapValue']), $products));
        $money = array_sum(array_column($analysis['money'], 'missing'));
        $leaks = array_values(array_filter($products, static fn ($p) => LeakCalculator::LEAK === $p['status'] && $p['gap'] > 0));

        return ['stock' => $stock, 'money' => $money, 'total' => $stock + $money, 'leaks' => $leaks, 'products' => $products, 'analysis' => $analysis];
    }

    /**
     * Équipe présente pendant un service : créneaux du planning qui chevauchent ses horaires, sauf absents.
     *
     * @return list<array{id: int, name: string}>
     */
    public function team(Cafe $cafe, \DateTimeImmutable $day, ?string $service): array
    {
        $window = null;
        foreach ($this->services($cafe) as $s) {
            if (null !== $service && mb_strtolower($s['label']) === mb_strtolower($service)) {
                $window = [self::minutes($s['start']), self::minutes($s['end'])];
            }
        }
        $team = [];
        foreach ($this->em->getRepository(Shift::class)->findBy(['cafe' => $cafe, 'date' => $day]) as $shift) {
            if ('absent' === $shift->getAttendance()) {
                continue;
            }
            if (null !== $window) {
                $end = $shift->getEndMinute() > $shift->getStartMinute() ? $shift->getEndMinute() : $shift->getEndMinute() + 24 * 60;
                $wEnd = $window[1] > $window[0] ? $window[1] : $window[1] + 24 * 60;
                if (min($end, $wEnd) - max($shift->getStartMinute(), $window[0]) <= 0) {
                    continue;
                }
            }
            $e = $shift->getEmployee();
            $team[$e->getId()] = ['id' => (int) $e->getId(), 'name' => $e->getName()];
        }
        usort($team, static fn ($a, $b) => strcmp($a['name'], $b['name']));

        return array_values($team);
    }

    /** « Passation · Matin » → « Matin » ; null si le motif ne nomme pas de service. */
    private static function serviceIn(?string $reason, string $prefix): ?string
    {
        if (null === $reason || !str_starts_with($reason, $prefix.' · ')) {
            return null;
        }

        return trim(substr($reason, \strlen($prefix.' · ')));
    }

    private static function minutes(string $hhmm): int
    {
        [$h, $m] = array_map('intval', explode(':', $hhmm) + [0, 0]);

        return $h * 60 + $m;
    }
}
