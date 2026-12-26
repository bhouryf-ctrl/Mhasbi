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
 * Celles notées pendant le comptage du tiroir y sont déjà (drawerOuts) ; les autres sont gardées dans dayOuts,
 * remis à jour chaque fois qu'une dépense, une facture ou une vente du jour change.
 */
#[AsDoctrineListener(Events::onFlush)]
#[AsDoctrineListener(Events::postFlush)]
final class DayOuts
{
    /** @var array<string, array{Cafe, \DateTimeImmutable}> */
    private array $days = [];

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
                }
            } elseif ($entity instanceof Expense || $entity instanceof Invoice) {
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
        $days = $this->days;
        $this->days = [];
        $changed = false;
        foreach ($days as [$cafe, $day]) {
            $changed = self::sync($em, $cafe, $day) || $changed;
        }
        if ($changed) {
            $em->flush();
        }
    }

    /**
     * Payé en espèces ce jour-là. Sans $all, seulement ce qui n'a pas déjà été noté en comptant le tiroir.
     *
     * @return list<array{type: string, id: int, label: string, amount: int, origin: ?string}>
     */
    public static function of(EntityManagerInterface $em, Cafe $cafe, \DateTimeImmutable $day, bool $all = false): array
    {
        $out = [];
        foreach ($em->getRepository(Expense::class)->findBy(['cafe' => $cafe, 'paidOn' => $day, 'paymentMethod' => PaymentMethod::Cash], ['id' => 'ASC']) as $e) {
            if ($all || Expense::FROM_COUNT !== $e->getOrigin()) {
                $out[] = ['type' => 'expense', 'id' => (int) $e->getId(), 'label' => $e->getLabel(), 'amount' => $e->getAmountPaid(), 'origin' => $e->getOrigin()];
            }
        }
        foreach ($em->getRepository(Invoice::class)->findBy(['cafe' => $cafe, 'paidOn' => $day, 'paymentMethod' => PaymentMethod::Cash, 'status' => DocumentStatus::Validated], ['id' => 'ASC']) as $i) {
            $out[] = ['type' => 'invoice', 'id' => (int) $i->getId(), 'label' => $i->getSupplier()?->getName() ?? 'Facture', 'amount' => $i->getTotalInclTax() ?? 0, 'origin' => null];
        }

        return $out;
    }

    /** Un tiroir déjà compté garde ses dépenses ; les nouvelles vont au tiroir encore à compter, sinon au dernier. */
    private static function sync(EntityManagerInterface $em, Cafe $cafe, \DateTimeImmutable $day): bool
    {
        $closures = array_values(array_filter(
            $em->getRepository(CashClosure::class)->findBy(['cafe' => $cafe, 'businessDate' => $day], ['id' => 'ASC']),
            static fn (CashClosure $c) => SalesHistoryImport::REGISTER !== $c->getRegister(),
        ));
        if ([] === $closures) {
            return false;
        }
        $left = array_sum(array_column(self::of($em, $cafe, $day), 'amount'));
        $drawers = ServiceDrawer::drawers($closures);
        $waiting = array_values(array_filter($drawers, static fn (CashClosure $c) => null === $c->getCountedCash()));
        $target = [] !== $waiting ? $waiting[\count($waiting) - 1] : $drawers[\count($drawers) - 1];
        $share = [];
        foreach ($drawers as $c) {
            if ($c !== $target && null !== $c->getCountedCash()) {
                $share[$c->getId()] = min($left, $c->getDayOuts());
                $left -= $share[$c->getId()];
            }
        }
        $share[$target->getId()] = $left;
        $changed = false;
        foreach ($closures as $c) {
            $amount = $share[$c->getId()] ?? 0;
            if ($amount !== $c->getDayOuts()) {
                $c->setDayOuts($amount);
                $changed = true;
            }
        }

        return $changed;
    }

    private function note(Cafe $cafe, ?\DateTimeImmutable $day): void
    {
        if (null !== $day) {
            $this->days[$cafe->getId().$day->format('Y-m-d')] = [$cafe, $day];
        }
    }
}
