<?php

namespace App\Service\Treasury;

use App\Entity\Cafe;
use App\Entity\CashClosure;
use App\Entity\Expense;
use App\Entity\Invoice;
use App\Entity\InvoicePayment;
use App\Entity\TreasuryTransfer;
use App\Enum\DocumentStatus;
use App\Enum\TreasuryAccount;
use App\Repository\QueryParams;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Trésorerie : soldes de caisse et de banque, échéancier et contrôle de caisse.
 *
 * Solde = solde de départ + encaissements des clôtures − factures et charges payées ± transferts.
 * Les espèces encaissées sont celles comptées à la clôture quand le gérant les a saisies.
 * Les paiements par carte sont comptés en banque le jour de la vente.
 */
final class TreasuryService
{
    public function __construct(private readonly EntityManagerInterface $em)
    {
    }

    /** @return array{cash: int, bank: int, total: int, asOf: string} */
    public function balances(Cafe $cafe, \DateTimeImmutable $asOf): array
    {
        $balance = [TreasuryAccount::Cash->value => $cafe->getOpeningCash(), TreasuryAccount::Bank->value => $cafe->getOpeningBank()];
        foreach ($this->movements($cafe, $asOf) as $m) {
            $balance[$m['account']] += $m['amount'];
        }

        return [
            'cash' => $balance['cash'],
            'bank' => $balance['bank'],
            'total' => $balance['cash'] + $balance['bank'],
            'asOf' => $asOf->format('Y-m-d'),
        ];
    }

    /**
     * Tous les mouvements de trésorerie depuis l'ouverture, du plus récent au plus ancien.
     *
     * « key » désigne toujours le même mouvement : le relevé de la banque est pointé avec elle.
     *
     * @return list<array{key: string, date: string, account: string, amount: int, label: string}>
     */
    public function movements(Cafe $cafe, \DateTimeImmutable $asOf): array
    {
        $start = $cafe->getTreasuryStartsOn();
        $params = ['cafe' => $cafe, 'from' => $start, 'to' => $asOf];
        $out = [];

        /** @var list<CashClosure> $closures */
        $closures = $this->em->createQueryBuilder()->select('c')->from(CashClosure::class, 'c')
            ->where('c.cafe = :cafe AND c.status = :v AND c.businessDate > :from AND c.businessDate <= :to')
            ->setParameters(QueryParams::of([...$params, 'v' => DocumentStatus::Validated]))->getQuery()->getResult();
        foreach ($closures as $c) {
            $date = $c->getBusinessDate()->format('Y-m-d');
            $label = \App\Service\Orders\ExpressOrders::REGISTER === $c->getRegister() ? 'Commandes à table' : sprintf('Caisse %s', $c->getRegister());
            $card = $c->getCardAmount() ?? 0;
            // Les remboursements de crédits en espèces sont comptés à part (plus bas), pas comme des ventes
            // « Salle et caisse » : les espèces des tables comptées dans ce tiroir restent à la vente des tables
            $cash = ($c->getCountedSalesCash() ?? $c->getExpectedCash() ?? (($c->getTotalCollected() ?? 0) - $card - $c->getCreditAmount() - $c->getOpenAmount())) - $c->getCreditRepaid() - $c->getSharedCash();
            if (0 !== $cash) {
                $out[] = ['date' => $date, 'account' => 'cash', 'amount' => $cash, 'label' => $label.' (espèces)', 'key' => 'cash:'.$c->getId()];
            }
            if (0 !== $card) {
                $out[] = ['date' => $date, 'account' => 'bank', 'amount' => $card, 'label' => $label.' (carte)', 'key' => 'card:'.$c->getId()];
            }
        }

        // Crédits clients remboursés : en caisse (espèces) ou en banque (carte, D17)
        foreach ($this->em->createQueryBuilder()->select('p')->from(\App\Entity\CustomerPayment::class, 'p')
            ->where('p.cafe = :cafe AND p.paidOn > :from AND p.paidOn <= :to')
            ->setParameters(QueryParams::of($params))->getQuery()->getResult() as $p) {
            $out[] = ['date' => $p->getPaidOn()->format('Y-m-d'), 'account' => 'cash' === $p->getMethod() ? 'cash' : 'bank', 'amount' => $p->getAmount(),
                'label' => sprintf('Crédit remboursé par %s', $p->getCustomer()->getName()), 'key' => 'repayment:'.$p->getId()];
        }

        // Partenaires facturés au mois : l'argent arrive en banque le jour où le gérant le marque encaissé
        $settled = $this->em->createQueryBuilder()->select('p.id', 'p.name', 'u.settledOn', 'SUM(u.paid) AS amount')
            ->from(\App\Entity\PartnerUse::class, 'u')->join('u.partner', 'p')
            ->where('u.cafe = :cafe AND u.settledOn > :from AND u.settledOn <= :to')
            ->setParameters(QueryParams::of($params))->groupBy('p.id, p.name, u.settledOn')->getQuery()->getArrayResult();
        foreach ($settled as $r) {
            if ((int) $r['amount'] > 0) {
                $out[] = ['date' => $r['settledOn']->format('Y-m-d'), 'account' => 'bank', 'amount' => (int) $r['amount'], 'label' => sprintf('Partenaire %s (facture du mois)', $r['name']), 'key' => 'partner:'.$r['id'].':'.$r['settledOn']->format('Y-m-d')];
            }
        }

        /** @var list<Invoice> $invoices */
        $invoices = $this->em->createQueryBuilder()->select('i')->from(Invoice::class, 'i')
            ->where('i.cafe = :cafe AND i.status = :v AND i.paidOn > :from AND i.paidOn <= :to')
            ->setParameters(QueryParams::of([...$params, 'v' => DocumentStatus::Validated]))->getQuery()->getResult();
        foreach ($invoices as $i) {
            // Payée en plusieurs fois : chaque paiement est compté à son jour, plus bas
            if (0 === $rest = $i->getSettledRest()) {
                continue;
            }
            $out[] = [
                'key' => 'invoice:'.$i->getId(),
                'date' => $i->getPaidOn()->format('Y-m-d'),
                'account' => $i->getPaymentMethod()->account()->value,
                'amount' => -$rest,
                'label' => sprintf('Facture %s n° %s', $i->getSupplier()?->getName() ?? '', $i->getNumber()),
            ];
        }

        /** @var list<InvoicePayment> $payments */
        $payments = $this->em->createQueryBuilder()->select('p', 'i')->from(InvoicePayment::class, 'p')->join('p.invoice', 'i')
            ->where('i.cafe = :cafe AND i.status = :v AND p.paidOn > :from AND p.paidOn <= :to')
            ->setParameters(QueryParams::of([...$params, 'v' => DocumentStatus::Validated]))->getQuery()->getResult();
        foreach ($payments as $p) {
            $i = $p->getInvoice();
            $out[] = [
                'key' => 'invoice-payment:'.$p->getId(),
                'date' => $p->getPaidOn()->format('Y-m-d'),
                'account' => $p->getMethod()->account()->value,
                'amount' => -$p->getAmount(),
                'label' => sprintf('Facture %s n° %s', $i->getSupplier()?->getName() ?? '', $i->getNumber()).($p->getAmount() < $i->getAmountToPay() ? ' (en partie)' : ''),
            ];
        }

        /** @var list<Expense> $expenses */
        $expenses = $this->em->createQueryBuilder()->select('e')->from(Expense::class, 'e')
            ->where('e.cafe = :cafe AND e.paidOn > :from AND e.paidOn <= :to')
            ->setParameters(QueryParams::of($params))->getQuery()->getResult();
        foreach ($expenses as $e) {
            $out[] = [
                'key' => 'expense:'.$e->getId(),
                'date' => $e->getPaidOn()->format('Y-m-d'),
                'account' => $e->getPaymentMethod()->account()->value,
                'amount' => -$e->getAmountPaid(),
                'label' => $e->getLabel(),
            ];
        }

        /** @var list<TreasuryTransfer> $transfers */
        $transfers = $this->em->createQueryBuilder()->select('t')->from(TreasuryTransfer::class, 't')
            ->where('t.cafe = :cafe AND t.date > :from AND t.date <= :to')
            ->setParameters(QueryParams::of($params))->getQuery()->getResult();
        foreach ($transfers as $t) {
            foreach (TreasuryAccount::cases() as $account) {
                if (0 !== $effect = $t->effectOn($account)) {
                    $out[] = ['date' => $t->getDate()->format('Y-m-d'), 'account' => $account->value, 'amount' => $effect, 'label' => $t->getLabel(), 'key' => 'transfer:'.$t->getId()];
                }
            }
        }

        usort($out, static fn ($a, $b) => strcmp($b['date'], $a['date']));

        return $out;
    }

    /**
     * Échéancier : factures validées et charges non payées, en retard ou dues dans les $days prochains jours.
     *
     * @return list<array<string, mixed>>
     */
    public function schedule(Cafe $cafe, \DateTimeImmutable $today, int $days = 30): array
    {
        $limit = $today->modify(sprintf('+%d days', $days));
        $items = [];

        /** @var list<Invoice> $invoices */
        $invoices = $this->em->createQueryBuilder()->select('i')->from(Invoice::class, 'i')
            ->where('i.cafe = :cafe AND i.status = :v AND i.paidOn IS NULL')
            ->setParameters(QueryParams::of(['cafe' => $cafe, 'v' => DocumentStatus::Validated]))->getQuery()->getResult();
        foreach ($invoices as $i) {
            $due = $i->getDueOn();
            if ($due <= $limit) {
                $items[] = self::item('invoice', $i->getId(), sprintf('%s n° %s', $i->getSupplier()?->getName() ?? 'Facture', $i->getNumber()), $due, $i->getRemaining(), $today)
                    + ['dueDateGuessed' => null === $i->getDueDate()];
            }
        }

        /** @var list<Expense> $expenses */
        $expenses = $this->em->createQueryBuilder()->select('e')->from(Expense::class, 'e')
            ->where('e.cafe = :cafe AND e.paidOn IS NULL')
            ->setParameter('cafe', $cafe)->getQuery()->getResult();
        foreach ($expenses as $e) {
            $due = $e->getDueDate() ?? $e->getIncurredOn();
            if ($due <= $limit) {
                $items[] = self::item('expense', $e->getId(), $e->getLabel(), $due, $e->getAmountPaid(), $today);
            }
        }

        usort($items, static fn ($a, $b) => strcmp($a['dueDate'], $b['dueDate']));

        return $items;
    }

    /**
     * Contrôle de caisse : écart entre espèces comptées et attendues, par clôture.
     *
     * @return list<array<string, mixed>>
     */
    public function cashGaps(Cafe $cafe, \DateTimeImmutable $from, \DateTimeImmutable $to): array
    {
        /** @var list<CashClosure> $closures */
        $closures = $this->em->createQueryBuilder()->select('c')->from(CashClosure::class, 'c')
            ->where('c.cafe = :cafe AND c.status = :v AND c.businessDate BETWEEN :from AND :to AND c.countedCash IS NOT NULL')
            ->setParameters(QueryParams::of(['cafe' => $cafe, 'v' => DocumentStatus::Validated, 'from' => $from, 'to' => $to]))
            ->orderBy('c.businessDate', 'DESC')->getQuery()->getResult();

        return array_values(array_filter(array_map(static fn (CashClosure $c) => null === $c->getCashGap() ? null : [
            'closureId' => $c->getId(),
            'date' => $c->getBusinessDate()->format('Y-m-d'),
            'register' => $c->getRegister(),
            'expected' => $c->getExpectedCash(),
            'counted' => $c->getCountedSalesCash(),
            'gap' => $c->getCashGap(),
        ], $closures)));
    }

    /** @return array<string, mixed> */
    private static function item(string $type, ?int $id, string $label, \DateTimeImmutable $due, int $amount, \DateTimeImmutable $today): array
    {
        return [
            'type' => $type,
            'id' => $id,
            'label' => $label,
            'dueDate' => $due->format('Y-m-d'),
            'amount' => $amount,
            'overdue' => $due < $today,
        ];
    }
}
