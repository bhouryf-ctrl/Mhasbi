<?php

namespace App\Service\Register;

use App\Entity\Cafe;
use App\Entity\CashClosure;
use App\Entity\Expense;
use App\Entity\Invoice;
use App\Enum\DocumentStatus;
use App\Enum\PaymentMethod;
use App\Service\Analytics\SalesHistoryImport;
use Doctrine\Bundle\DoctrineBundle\Attribute\AsDoctrineListener;
use Doctrine\ORM\EntityManagerInterface;
use Doctrine\ORM\Event\OnFlushEventArgs;
use Doctrine\ORM\Event\PostFlushEventArgs;
use Doctrine\ORM\Events;

/**
 * Dépenses et factures payées en espèces : elles sortent du tiroir de leur jour de paiement, une seule fois.
 * Celles notées pendant le comptage du tiroir y sont déjà (drawerOuts) ; les autres sont gardées dans dayOuts.
 * Un tiroir compté prend celles notées avant son comptage ; notées après, elles ne changent plus son écart,
 * sauf une dépense oubliée ajoutée pendant la clôture.
 */
#[AsDoctrineListener(Events::onFlush)]
#[AsDoctrineListener(Events::postFlush)]
final class DayOuts
{
    /** @var array<string, array{Cafe, \DateTimeImmutable}> */
    private array $days = [];

    /** @var array<int, CashClosure> tiroirs qui viennent d'être comptés */
    private array $counted = [];

    public function onFlush(OnFlushEventArgs $args): void
    {
        $uow = $args->getObjectManager()->getUnitOfWork();
        foreach ([...$uow->getScheduledEntityInsertions(), ...$uow->getScheduledEntityUpdates(), ...$uow->getScheduledEntityDeletions()] as $entity) {
            $set = $uow->getEntityChangeSet($entity);
            if ($entity instanceof CashClosure) {
                // Ce que ce service écrit lui-même ne le relance pas
                if ([] === $set || [] !== array_intersect(['countedCash', 'countedWith', 'businessDate', 'register', 'forService'], array_keys($set))) {
                    $this->note($entity->getCafe(), $entity->getBusinessDate());
                    $this->note($entity->getCafe(), $set['businessDate'][0] ?? null);
                    if (isset($set['countedCash']) && null !== $entity->getCountedCash()) {
                        $this->counted[spl_object_id($entity)] = $entity;
                    }
                }
            } elseif (($entity instanceof Expense || $entity instanceof Invoice) && ['drawer'] !== array_keys($set)) {
                $this->note($entity->getCafe(), $entity->getPaidOn());
                $this->note($entity->getCafe(), $set['paidOn'][0] ?? null);
            }
        }
    }

    public function postFlush(PostFlushEventArgs $args): void
    {
        if ([] === $this->days) {
            return;
        }
        $em = $args->getObjectManager();
        [$days, $counted, $this->days, $this->counted] = [$this->days, $this->counted, [], []];
        $changed = false;
        foreach ($days as [$cafe, $day]) {
            $changed = self::sync($em, $cafe, $day, array_values($counted)) || $changed;
        }
        if ($changed) {
            $em->flush();
        }
    }

    /**
     * Partage les paiements du jour entre les tiroirs. true : quelque chose a changé, à enregistrer.
     *
     * @param list<CashClosure> $justCounted
     */
    public static function sync(EntityManagerInterface $em, Cafe $cafe, \DateTimeImmutable $day, array $justCounted = []): bool
    {
        $closures = array_values(array_filter(
            $em->getRepository(CashClosure::class)->findBy(['cafe' => $cafe, 'businessDate' => $day], ['id' => 'ASC']),
            static fn (CashClosure $c) => SalesHistoryImport::REGISTER !== $c->getRegister(),
        ));
        if ([] === $closures) {
            return false;
        }
        $drawers = ServiceDrawer::drawers($closures);
        $waiting = array_values(array_filter($drawers, static fn (CashClosure $c) => null === $c->getCountedCash()));
        $done = array_values(array_filter($drawers, static fn (CashClosure $c) => null !== $c->getCountedCash()));
        $fresh = array_values(array_filter($done, static fn (CashClosure $c) => \in_array($c, $justCounted, true)));
        $changed = false;
        $share = [];
        $paid = self::payables($em, $cafe, $day);
        // Payé autrement ou un autre jour depuis : ne sort plus de ce tiroir
        foreach ([Expense::class, Invoice::class] as $class) {
            foreach ($em->getRepository($class)->findBy(['cafe' => $cafe, 'drawer' => $closures]) as $x) {
                if (!\in_array($x, $paid, true)) {
                    $x->setDrawer(null);
                    $changed = true;
                }
            }
        }
        foreach ($paid as $x) {
            $drawer = \in_array($x->getDrawer(), $done, true) ? $x->getDrawer() : null;
            $drawer ??= $fresh[0] ?? null;
            if (null === $drawer && [] === $waiting && $x instanceof Expense && Expense::FROM_CLOSING === $x->getOrigin()) {
                $drawer = $done[\count($done) - 1];
            }
            if ($drawer !== $x->getDrawer()) {
                $x->setDrawer($drawer);
                $changed = true;
            }
            $to = $drawer ?? ($waiting[\count($waiting) - 1] ?? null);
            if (null !== $to) {
                $share[$to->getId()] = ($share[$to->getId()] ?? 0) + self::amount($x);
            }
        }
        foreach ($closures as $c) {
            $amount = $share[$c->getId()] ?? 0;
            if ($amount !== $c->getDayOuts()) {
                $c->setDayOuts($amount);
                $changed = true;
            }
        }

        return $changed;
    }

    /**
     * Dépenses sorties de ce tiroir : celles qu'il a prises, ou celles qui attendent tant qu'il n'est pas compté.
     *
     * @return list<array{id: int, label: string, amount: int, removable: bool}>
     */
    public static function of(EntityManagerInterface $em, CashClosure $c): array
    {
        if (0 === $c->getDayOuts() || null === $c->getBusinessDate()) {
            return [];
        }
        $own = null === $c->getCountedCash() ? null : $c;

        return array_map(static fn (Expense|Invoice $x) => [
            'id' => (int) $x->getId(), 'label' => $x instanceof Expense ? $x->getLabel() : ($x->getSupplier()?->getName() ?? 'Facture'), 'amount' => self::amount($x),
            'removable' => $x instanceof Expense && Expense::FROM_CLOSING === $x->getOrigin(),
        ], array_values(array_filter(self::payables($em, $c->getCafe(), $c->getBusinessDate()), static fn (Expense|Invoice $x) => $x->getDrawer() === $own)));
    }

    /** @return list<Expense|Invoice> payés en espèces ce jour-là, sauf les sorties notées en comptant le tiroir */
    private static function payables(EntityManagerInterface $em, Cafe $cafe, \DateTimeImmutable $day): array
    {
        $paid = ['cafe' => $cafe, 'paidOn' => $day, 'paymentMethod' => PaymentMethod::Cash];

        return [
            ...array_values(array_filter($em->getRepository(Expense::class)->findBy($paid, ['id' => 'ASC']), static fn (Expense $e) => Expense::FROM_COUNT !== $e->getOrigin())),
            ...$em->getRepository(Invoice::class)->findBy($paid + ['status' => DocumentStatus::Validated], ['id' => 'ASC']),
        ];
    }

    private static function amount(Expense|Invoice $x): int
    {
        return $x instanceof Expense ? $x->getAmountPaid() : ($x->getTotalInclTax() ?? 0);
    }

    private function note(Cafe $cafe, ?\DateTimeImmutable $day): void
    {
        if (null !== $day) {
            $this->days[$cafe->getId().$day->format('Y-m-d')] = [$cafe, $day];
        }
    }
}
