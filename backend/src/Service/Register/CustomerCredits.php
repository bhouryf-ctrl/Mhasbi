<?php

namespace App\Service\Register;

use App\Entity\Cafe;
use App\Entity\CustomerAccount;
use App\Entity\CustomerPayment;
use App\Entity\RegisterTicket;
use App\Entity\User;
use App\Exception\BusinessRuleException;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Crédit client (« kredi ») : qui doit combien, et « il a payé ».
 * Dû = tickets à crédit non annulés − remboursements.
 */
final class CustomerCredits
{
    public const METHODS = ['cash', 'card', 'd17'];

    public function __construct(private readonly EntityManagerInterface $em, private readonly \App\Service\Fiscal\FiscalJournal $journal)
    {
    }

    public function owed(CustomerAccount $customer): int
    {
        return $this->sold($customer) - $this->repaid($customer);
    }

    /**
     * Clients du café avec ce qu'ils doivent, les plus gros d'abord.
     *
     * @return list<array<string, mixed>>
     */
    public function balances(Cafe $cafe): array
    {
        $sold = array_column($this->em->createQueryBuilder()->select('IDENTITY(t.customer) AS id', 'SUM(t.total) AS amount', 'MAX(t.createdAt) AS last')
            ->from(RegisterTicket::class, 't')
            ->where('t.cafe = :cafe AND t.paymentMethod = :credit AND t.status = :paid AND t.customer IS NOT NULL')
            ->setParameter('cafe', $cafe)->setParameter('credit', 'credit')->setParameter('paid', RegisterTicket::PAID)
            ->groupBy('t.customer')->getQuery()->getArrayResult(), null, 'id');
        $repaid = array_column($this->em->createQueryBuilder()->select('IDENTITY(p.customer) AS id', 'SUM(p.amount) AS amount')
            ->from(CustomerPayment::class, 'p')->where('p.cafe = :cafe')->setParameter('cafe', $cafe)
            ->groupBy('p.customer')->getQuery()->getArrayResult(), 'amount', 'id');
        $out = [];
        foreach ($this->em->getRepository(CustomerAccount::class)->findBy(['cafe' => $cafe], ['name' => 'ASC']) as $c) {
            $s = $sold[$c->getId()] ?? null;
            $owed = (int) ($s['amount'] ?? 0) - (int) ($repaid[$c->getId()] ?? 0);
            $last = $s['last'] ?? null;
            $out[] = [
                'id' => $c->getId(), 'name' => $c->getName(), 'phone' => $c->getPhone(), 'creditLimit' => $c->getCreditLimit(),
                'owed' => $owed,
                'lastCredit' => $last instanceof \DateTimeInterface ? $last->format('Y-m-d') : (null === $last ? null : substr((string) $last, 0, 10)),
            ];
        }
        usort($out, static fn ($a, $b) => $b['owed'] <=> $a['owed'] ?: strcmp($a['name'], $b['name']));

        return $out;
    }

    /** « Il a payé » : l'argent entre ce jour-là en caisse (espèces) ou en banque (carte, D17). */
    public function repay(CustomerAccount $customer, int $amount, string $method, ?User $by, ?\DateTimeImmutable $on = null): CustomerPayment
    {
        if ($amount <= 0) {
            throw new BusinessRuleException(['Le montant doit être positif.']);
        }
        if (!\in_array($method, self::METHODS, true)) {
            throw new BusinessRuleException(['Paiement attendu : espèces, carte ou D17.']);
        }
        $owed = $this->owed($customer);
        if ($amount > $owed) {
            throw new BusinessRuleException([sprintf('%s ne doit que %s.', $customer->getName(), \App\Service\Money::format(max(0, $owed)))]);
        }
        $payment = new CustomerPayment($customer, $amount, $method, $on ?? $customer->getCafe()->businessDay(), $by);
        $this->em->persist($payment);
        // En espèces : l'argent va dans le tiroir de la caisse du jour, que le comptage doit retrouver
        if ('cash' === $method) {
            $closure = $this->em->getRepository(\App\Entity\CashClosure::class)->findOneBy(['cafe' => $customer->getCafe(), 'businessDate' => $payment->getPaidOn(), 'register' => RegisterSales::REGISTER]);
            $closure?->setCreditRepaid($closure->getCreditRepaid() + $amount);
        }
        $this->em->flush();
        $this->journal->record($customer->getCafe(), \App\Entity\FiscalEntry::REPAYMENT, null, $amount, ['customer' => $customer->getName(), 'method' => $method]);

        return $payment;
    }

    /** @return list<array<string, mixed>> tickets à crédit et remboursements du client, du plus récent au plus ancien */
    public function history(CustomerAccount $customer): array
    {
        $rows = [];
        foreach ($this->em->getRepository(RegisterTicket::class)->findBy(['customer' => $customer, 'paymentMethod' => 'credit'], ['createdAt' => 'DESC']) as $t) {
            $rows[] = ['kind' => 'credit', 'date' => $t->getBusinessDate()->format('Y-m-d'), 'at' => $t->getCreatedAt()->format(\DATE_ATOM), 'amount' => $t->getTotal(),
                'label' => sprintf('Ticket %06d', $t->getTicketNumber()), 'cancelled' => !$t->isPaid(), 'by' => $t->getSellerName()];
        }
        foreach ($this->em->getRepository(CustomerPayment::class)->findBy(['customer' => $customer], ['createdAt' => 'DESC']) as $p) {
            $rows[] = ['kind' => 'payment', 'date' => $p->getPaidOn()->format('Y-m-d'), 'at' => $p->getCreatedAt()->format(\DATE_ATOM), 'amount' => $p->getAmount(),
                'label' => 'Remboursement ('.RegisterTicket::LABELS[$p->getMethod()].')', 'cancelled' => false, 'by' => $p->getRecordedBy()?->getDisplayName()];
        }
        usort($rows, static fn ($a, $b) => $b['at'] <=> $a['at']);

        return $rows;
    }

    /** Remboursements en espèces d'un jour (pour la caisse ouverte après eux) */
    public function cashRepaidOn(Cafe $cafe, \DateTimeImmutable $day): int
    {
        return (int) $this->em->createQueryBuilder()->select('SUM(p.amount)')->from(CustomerPayment::class, 'p')
            ->where('p.cafe = :cafe AND p.paidOn = :day AND p.method = :cash')
            ->setParameter('cafe', $cafe)->setParameter('day', $day->setTime(0, 0))->setParameter('cash', 'cash')
            ->getQuery()->getSingleScalarResult();
    }

    private function sold(CustomerAccount $customer): int
    {
        return (int) $this->em->createQueryBuilder()->select('SUM(t.total)')->from(RegisterTicket::class, 't')
            ->where('t.customer = :c AND t.paymentMethod = :credit AND t.status = :paid')
            ->setParameter('c', $customer)->setParameter('credit', 'credit')->setParameter('paid', RegisterTicket::PAID)
            ->getQuery()->getSingleScalarResult();
    }

    private function repaid(CustomerAccount $customer): int
    {
        return (int) $this->em->createQueryBuilder()->select('SUM(p.amount)')->from(CustomerPayment::class, 'p')
            ->where('p.customer = :c')->setParameter('c', $customer)->getQuery()->getSingleScalarResult();
    }
}
