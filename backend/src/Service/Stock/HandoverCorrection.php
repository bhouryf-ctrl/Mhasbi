<?php

namespace App\Service\Stock;

use App\Entity\Cafe;
use App\Entity\PlanningRules;
use App\Entity\Product;
use App\Entity\StockCount;
use App\Entity\StockMovement;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Corriger ou annuler les restants et la casse d'un service. Les ventes et achats enregistrés depuis gardent leur effet,
 * et un comptage fait après ce service garde le stock qu'il a trouvé : seul son écart change.
 */
final class HandoverCorrection
{
    public function __construct(private readonly EntityManagerInterface $em, private readonly StockLedger $ledger)
    {
    }

    /** Les restants de ce service sont-ils comptés (et pas seulement la casse) ? */
    public function counted(Cafe $cafe, \DateTimeImmutable $day, string $service): bool
    {
        return [] !== $this->counts($cafe, $day, $service);
    }

    /**
     * Défait ce qui était noté pour ce service.
     *
     * @return array<int, array{product: Product, stock: int, counted: ?int, later: ?StockCount}> produit => ce qu'il y avait avant de défaire
     */
    public function undo(Cafe $cafe, \DateTimeImmutable $day, string $service): array
    {
        $old = [];
        $note = function (Product $p, ?StockCount $count) use (&$old, $day, $service): void {
            $old[$p->getId()] ??= ['product' => $p, 'stock' => $p->getQuantity(), 'counted' => $count?->getCounted(), 'later' => $this->later($p, $day, $service, $count)];
        };
        foreach ($this->counts($cafe, $day, $service) as $count) {
            $note($count->getProduct(), $count);
            $this->em->remove($count);
        }
        $movements = $this->em->createQuery('SELECT m FROM '.StockMovement::class.' m WHERE m.cafe = :cafe AND m.occurredOn = :day AND LOWER(m.reason) IN (:reasons) ORDER BY m.id DESC')
            ->setParameter('cafe', $cafe)->setParameter('day', $day, 'date_immutable')
            ->setParameter('reasons', [mb_strtolower("Casse · $service"), mb_strtolower("Passation · $service")])->getResult();
        foreach ($movements as $m) {
            $note($m->getProduct(), null);
            $this->ledger->cancel($m);
        }
        $this->em->flush();

        return $old;
    }

    /**
     * Stock à atteindre : le compté corrigé, plus ou moins ce qui a bougé depuis.
     *
     * @param array{product: Product, stock: int, counted: ?int, later: ?StockCount}|null $old
     */
    public static function target(?array $old, int $remaining): int
    {
        return null === ($old['counted'] ?? null) ? $remaining : $old['stock'] + $remaining - $old['counted'];
    }

    /**
     * Le comptage suivant garde le stock qu'il a trouvé.
     *
     * @param array<int, array{product: Product, stock: int, counted: ?int, later: ?StockCount}> $old
     */
    public function settle(array $old): void
    {
        foreach ($old as ['product' => $product, 'stock' => $stock, 'later' => $later]) {
            $change = $product->getQuantity() - $stock;
            if (null === $later || 0 === $change) {
                continue;
            }
            $later->setExpected($later->getExpected() + $change);
            $this->ledger->adjustTo($product, $stock, $later->getCountedOn(), null === $later->getService() ? 'Inventaire' : 'Passation · '.$later->getService());
        }
    }

    /** @return list<StockCount> */
    private function counts(Cafe $cafe, \DateTimeImmutable $day, string $service): array
    {
        return $this->em->createQuery('SELECT s FROM '.StockCount::class.' s WHERE s.cafe = :cafe AND s.countedOn = :day AND LOWER(s.service) = :service ORDER BY s.id ASC')
            ->setParameter('cafe', $cafe)->setParameter('day', $day, 'date_immutable')->setParameter('service', mb_strtolower($service))->getResult();
    }

    /** Premier comptage du produit fait après ce service, dans l'ordre des services du planning (un matin corrigé reste avant le soir). */
    private function later(Product $product, \DateTimeImmutable $day, string $service, ?StockCount $count): ?StockCount
    {
        $rules = $this->em->getRepository(PlanningRules::class)->findOneBy(['cafe' => $product->getCafe()]) ?? new PlanningRules($product->getCafe());
        $order = array_flip(array_map(static fn (array $s) => mb_strtolower((string) $s['label']), array_values($rules->getShifts())));
        $rank = $order[mb_strtolower($service)] ?? null;
        $after = function (StockCount $c) use ($day, $order, $rank, $count): bool {
            if ($c->getCountedOn()->format('Y-m-d') !== $day->format('Y-m-d')) {
                return $c->getCountedOn() > $day;
            }
            $other = $order[mb_strtolower((string) $c->getService())] ?? null;

            return null !== $rank && null !== $other ? $other > $rank : null !== $count && $c->getId() > $count->getId();
        };
        $found = array_filter($this->em->getRepository(StockCount::class)->findBy(['product' => $product], ['countedOn' => 'ASC', 'id' => 'ASC']), static fn (StockCount $c) => $c !== $count && $after($c));
        usort($found, static fn (StockCount $a, StockCount $b) => [$a->getCountedOn(), $order[mb_strtolower((string) $a->getService())] ?? \PHP_INT_MAX, $a->getId()] <=> [$b->getCountedOn(), $order[mb_strtolower((string) $b->getService())] ?? \PHP_INT_MAX, $b->getId()]);

        return $found[0] ?? null;
    }
}
