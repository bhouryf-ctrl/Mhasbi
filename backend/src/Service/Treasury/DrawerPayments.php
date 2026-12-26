<?php

namespace App\Service\Treasury;

use App\Entity\Cafe;
use App\Entity\CashClosure;
use App\Entity\InvoicePayment;
use App\Enum\DocumentStatus;
use App\Service\Register\ServiceDrawer;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Factures payées avec les espèces du tiroir : une sortie de caisse, déduite quand le tiroir est compté
 * pour que l'écart de caisse reste juste.
 */
final class DrawerPayments
{
    public function __construct(private readonly EntityManagerInterface $em)
    {
    }

    /**
     * Tiroir du jour : ouvert tant qu'il n'est pas compté ; montant null si les ventes du jour ne sont pas encore connues.
     *
     * @return array{open: bool, available: ?int}
     */
    public function drawer(Cafe $cafe, \DateTimeImmutable $day): array
    {
        $closures = $this->em->getRepository(CashClosure::class)->findBy(['cafe' => $cafe, 'businessDate' => $day, 'status' => DocumentStatus::Validated], ['id' => 'ASC']);
        $drawers = ServiceDrawer::drawers($closures);
        $waiting = array_values(array_filter($drawers, static fn (CashClosure $c) => null === $c->getCountedCash() && null === $c->getCountedWith()));
        if ([] === $waiting) {
            return ['open' => [] === $drawers, 'available' => null];
        }
        $available = -$this->pending($cafe, $day);
        // Plusieurs services pas encore comptés partagent le même tiroir
        $all = array_filter($closures, static fn (CashClosure $c) => \in_array($c, $waiting, true) || (ServiceDrawer::isService($c) && null === $c->getCountedCash() && null === $c->getCountedWith()));
        foreach ($all as $c) {
            if (null === $c->getExpectedCash()) {
                return ['open' => true, 'available' => null];
            }
            $available += ($c->getOpeningFloat() ?? 0) + $c->getExpectedCash() - $c->getDrawerOuts();
        }

        return ['open' => true, 'available' => max(0, $available)];
    }

    /** Sorties du jour pas encore déduites d'un tiroir compté */
    public function pending(Cafe $cafe, \DateTimeImmutable $day): int
    {
        return array_sum(array_map(static fn (InvoicePayment $p) => $p->getAmount(), $this->waiting($cafe, $day)));
    }

    /** Le tiroir vient d'être compté : ses sorties du jour lui sont rattachées. Renvoie ce qu'il faut ajouter aux sorties. */
    public function attach(CashClosure $closure): int
    {
        if (null === $closure->getBusinessDate() || null === $closure->getCountedCash()) {
            return 0;
        }
        $sum = 0;
        foreach ($this->waiting($closure->getCafe(), $closure->getBusinessDate()) as $p) {
            $p->setClosure($closure);
            $sum += $p->getAmount();
        }

        return $sum;
    }

    /** Le comptage d'une vente est repris sur une autre : les sorties suivent. */
    public function move(CashClosure $from, CashClosure $to): void
    {
        foreach ($this->em->getRepository(InvoicePayment::class)->findBy(['closure' => $from]) as $p) {
            $p->setClosure($to);
        }
    }

    /** Paiement annulé : l'argent n'est pas sorti du tiroir. */
    public function release(InvoicePayment $payment): void
    {
        $closure = $payment->getClosure();
        $closure?->setDrawer($closure->getOpeningFloat(), $closure->getDrawerOuts() - $payment->getAmount());
        $payment->setClosure(null);
    }

    /** @return list<InvoicePayment> */
    private function waiting(Cafe $cafe, \DateTimeImmutable $day): array
    {
        return $this->em->createQuery('SELECT p FROM App\Entity\InvoicePayment p JOIN p.invoice i WHERE i.cafe = :cafe AND p.fromDrawer = true AND p.closure IS NULL AND p.paidOn = :day')
            ->setParameter('cafe', $cafe)->setParameter('day', $day, 'date_immutable')->getResult();
    }
}
