<?php

namespace App\Service\Accounting;

use App\Entity\Cafe;
use App\Entity\ClosedPayslip;
use App\Entity\Expense;
use App\Entity\SalaryPayment;
use App\Entity\TreasuryTransfer;
use App\Enum\PaymentMethod;
use App\Enum\TreasuryAccount;
use App\Repository\QueryParams;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Comptabilité générale en partie double, construite à partir des documents de Mhasbi :
 * ventes (clôtures de caisse validées), achats (factures validées), charges, paie clôturée,
 * versements de salaires et virements entre caisse et banque.
 *
 * Comptes du système comptable des entreprises tunisien proposés par Mhasbi : le comptable les vérifie
 * et les ajuste (les comptes des catégories de charges sont modifiables). Montants en millimes.
 */
final class GeneralLedger
{
    /** Libellés des comptes utilisés par Mhasbi (les comptes de charges des catégories gardent le nom de la catégorie). */
    public const ACCOUNTS = [
        '401' => 'Fournisseurs d\'exploitation',
        '425' => 'Personnel – rémunérations dues',
        '432' => 'État – impôts retenus à la source (IRPP, CSS)',
        '436' => 'État – TFP et FOPROLOS à payer',
        '43661' => 'État – TVA collectée',
        '43662' => 'État – TVA déductible',
        '453' => 'Sécurité sociale (CNSS)',
        '455' => 'Associés – comptes courants (apports et retraits de l\'exploitant)',
        '531' => 'Caisse',
        '532' => 'Banque',
        '607' => 'Achats de marchandises',
        '640' => 'Salaires et compléments de salaires',
        '647' => 'Charges sociales légales',
        '661' => 'Impôts et taxes sur rémunérations',
        '663' => 'Droits de timbre',
        '706' => 'Ventes (restauration et boissons)',
    ];

    public const JOURNALS = ['VT' => 'Ventes', 'AC' => 'Achats', 'OD' => 'Charges et opérations diverses', 'PA' => 'Paie', 'TR' => 'Trésorerie'];

    public const CLASSES = [
        '1' => 'Capitaux propres et passifs non courants', '2' => 'Actifs non courants', '3' => 'Stocks', '4' => 'Tiers',
        '5' => 'Trésorerie', '6' => 'Charges', '7' => 'Produits',
    ];

    public function __construct(
        private readonly EntityManagerInterface $em,
        private readonly AccountingReport $report,
    ) {
    }

    /**
     * Écritures de la période, par date.
     *
     * @return array{entries: list<array{journal: string, journalLabel: string, number: int, date: string, ref: string, label: string, lines: list<array{account: string, accountLabel: string, debit: int, credit: int}>}>, warnings: list<string>}
     */
    /**
     * @param (callable(string): array{closed: bool, slips: list<array<string, mixed>>})|null $payslips bulletins d'un mois
     *                                                                                                   (clôturés, sinon calculés)
     */
    public function entries(Cafe $cafe, Period $p, ?callable $payslips = null): array
    {
        $labels = $this->accountLabels($cafe);
        $entries = [];
        $warnings = [];
        $add = function (string $journal, \DateTimeImmutable $date, string $ref, string $label, array $lines) use (&$entries, $labels): void {
            $lines = array_values(array_filter($lines, static fn (array $l) => 0 !== $l[1] || 0 !== $l[2]));
            if ([] === $lines) {
                return;
            }
            $entries[] = [
                'journal' => $journal, 'journalLabel' => self::JOURNALS[$journal], 'date' => $date->format('Y-m-d'), 'ref' => $ref, 'label' => $label,
                'lines' => array_map(static fn (array $l) => ['account' => $l[0], 'accountLabel' => $labels[$l[0]] ?? self::ACCOUNTS[$l[0]] ?? 'Compte '.$l[0], 'debit' => $l[1], 'credit' => $l[2]], $lines),
            ];
        };
        $treasury = static fn (?PaymentMethod $m) => PaymentMethod::Cash === $m || null === $m ? '531' : '532';

        // Ventes : une écriture par clôture de caisse validée
        foreach ($this->report->salesJournal($cafe, $p) as $s) {
            $card = min((int) ($s['card'] ?? 0), $s['totalInclTax']);
            $add('VT', new \DateTimeImmutable($s['date']), 'CAISSE-'.$s['date'].'-'.$s['register'], 'Ventes du '.self::fr($s['date']).' ('.$s['register'].')', [
                ['531', $s['totalInclTax'] - $card, 0],
                ['532', $card, 0],
                ['706', 0, $s['totalExclTax']],
                ['43661', 0, $s['vat']],
            ]);
        }

        // Achats : facture validée (au fournisseur), puis son paiement
        foreach ($this->report->invoices($cafe, $p) as $i) {
            $excl = (int) ($i->getTotalExclTax() ?? 0);
            $vat = (int) ($i->getTotalTax() ?? 0);
            $stamp = $i->getStampDuty();
            $total = (int) ($i->getTotalInclTax() ?? $excl + $vat + $stamp);
            $excl = $total - $vat - $stamp; // le TTC fait foi
            $account = $i->isOverhead() ? ($i->getCategory()?->getAccountCode() ?? '607') : '607';
            $supplier = $i->getSupplier()?->getName() ?? $i->getReadSupplierName() ?? 'Fournisseur';
            $ref = 'FACT-'.($i->getNumber() ?? $i->getId());
            $add('AC', $i->getIssuedOn(), $ref, 'Facture '.$supplier.($i->getNumber() ? ' n° '.$i->getNumber() : ''), [
                [$account, $excl, 0], ['43662', $vat, 0], ['663', $stamp, 0], ['401', 0, $total],
            ]);
        }
        foreach ($this->paidInvoices($cafe, $p) as $i) {
            $total = (int) ($i->getTotalInclTax() ?? (int) $i->getTotalExclTax() + (int) $i->getTotalTax() + $i->getStampDuty());
            $supplier = $i->getSupplier()?->getName() ?? $i->getReadSupplierName() ?? 'Fournisseur';
            $add('TR', $i->getPaidOn(), 'REG-FACT-'.($i->getNumber() ?? $i->getId()), 'Paiement '.$supplier, [['401', $total, 0], [$treasury($i->getPaymentMethod()), 0, $total]]);
        }

        // Charges : constatées à leur date ; les versements de salaires soldent la paie (425)
        $closedMonths = array_flip($this->em->createQueryBuilder()->select('DISTINCT c.month')->from(ClosedPayslip::class, 'c')
            ->where('c.cafe = :cafe')->setParameter('cafe', $cafe)->getQuery()->getSingleColumnResult());
        $salaryExpenses = [];
        foreach ($this->em->getRepository(SalaryPayment::class)->findBy(['cafe' => $cafe]) as $sp) {
            $salaryExpenses[$sp->getExpense()->getId()] = $sp;
        }
        foreach ($this->report->expenses($cafe, $p) as $e) {
            $sp = $salaryExpenses[$e->getId()] ?? null;
            if (null !== $sp) {
                // Paie constatée (clôturée ou estimée) : le versement solde le net dû (425) ; sinon il est compté directement en salaires (640)
                $debit = null !== $payslips || isset($closedMonths[$sp->getMonth()]) ? '425' : '640';
                $add('TR', $sp->getPaidOn(), 'SAL-'.$e->getId(), $e->getLabel(), [[$debit, $e->getAmountInclTax(), 0], [$treasury($e->getPaymentMethod()), 0, $e->getAmountInclTax()]]);
                continue;
            }
            $add('OD', $e->getIncurredOn(), 'CHG-'.$e->getId(), $e->getLabel(), [
                [$e->getCategory()->getAccountCode(), $e->getAmountExclTax(), 0], ['43662', $e->getVat(), 0], ['401', 0, $e->getAmountInclTax()],
            ]);
        }
        foreach ($this->paidExpenses($cafe, $p) as $e) {
            if (isset($salaryExpenses[$e->getId()])) {
                continue;
            }
            $add('TR', $e->getPaidOn(), 'REG-CHG-'.$e->getId(), 'Paiement '.$e->getLabel(), [['401', $e->getAmountInclTax(), 0], [$treasury($e->getPaymentMethod()), 0, $e->getAmountInclTax()]]);
        }

        // Paie : une écriture par mois, ventilée par poste ; tant que le mois n'est pas clôturé, elle est estimée
        // d'après les bulletins calculés (même chiffre que la paie et le bilan du mois)
        $open = [];
        $today = new \DateTimeImmutable('today');
        for ($m = $p->from->modify('first day of this month'); $m <= $p->to && $m <= $today; $m = $m->modify('+1 month')) {
            $month = $m->format('Y-m');
            $last = $m->modify('last day of this month');
            $closed = $this->em->getRepository(ClosedPayslip::class)->findBy(['cafe' => $cafe, 'month' => $month]);
            if ([] !== $closed) {
                $add('PA', $last, 'PAIE-'.$month, 'Paie de '.$m->format('m/Y'), self::payrollLines(array_map(static fn (ClosedPayslip $c) => $c->getData(), $closed)));
                continue;
            }
            $open[] = $month;
            if (null !== $payslips) {
                $add('PA', $last, 'PAIE-'.$month, 'Paie de '.$m->format('m/Y').' (estimée, pas encore clôturée)', self::payrollLines($payslips($month)['slips']));
            }
        }
        if (null !== $payslips && \in_array($today->format('Y-m'), $open, true)) {
            $warnings[] = sprintf('La paie de %s (mois en cours) est estimée : elle sera exacte une fois clôturée.', $today->format('m/Y'));
        }
        $open = array_values(array_filter($open, static fn (string $m) => $m < $today->format('Y-m')));
        if ([] !== $open && $this->em->getRepository(\App\Entity\Employee::class)->count(['cafe' => $cafe]) > 0) {
            $list = array_map(static fn (string $m) => (new \DateTimeImmutable($m.'-01'))->format('m/Y'), $open);
            $warnings[] = (\count($list) > 3 ? sprintf('%d mois de paie à clôturer (de %s à %s)', \count($list), $list[0], end($list)) : 'Paie à clôturer : '.implode(', ', $list))
                .(null !== $payslips ? ' : les salaires de ces mois sont estimés. Clôturez-les dans Paie > Lancer la paie.' : ' : seuls les salaires versés sont comptés.');
        }

        // Virements entre caisse et banque, apports et retraits de l'exploitant
        $transfers = $this->em->createQueryBuilder()->select('t')->from(TreasuryTransfer::class, 't')
            ->where('t.cafe = :cafe AND t.date BETWEEN :from AND :to')
            ->setParameters(QueryParams::of(['cafe' => $cafe, 'from' => $p->from, 'to' => $p->to]))->orderBy('t.date')->getQuery()->getResult();
        $code = static fn (?TreasuryAccount $a) => null === $a ? '455' : (TreasuryAccount::Cash === $a ? '531' : '532');
        foreach ($transfers as $t) {
            $add('TR', $t->getDate(), 'VIR-'.$t->getId(), $t->getLabel(), [[$code($t->getToAccount()), $t->getAmount(), 0], [$code($t->getFromAccount()), 0, $t->getAmount()]]);
        }

        usort($entries, static fn (array $a, array $b) => [$a['date'], array_search($a['journal'], array_keys(self::JOURNALS), true), $a['ref']]
            <=> [$b['date'], array_search($b['journal'], array_keys(self::JOURNALS), true), $b['ref']]);
        foreach ($entries as $n => &$entry) {
            $entry['number'] = $n + 1;
        }

        return ['entries' => $entries, 'warnings' => $warnings];
    }

    /**
     * Lignes de l'écriture de paie d'un mois, à partir des bulletins (clôturés ou calculés) :
     * débit 640/647/661 ventilés par poste, crédit 453/432/436/425.
     *
     * @param list<array<string, mixed>> $slips
     *
     * @return list<array{0: string, 1: int, 2: int, 3?: string}>
     */
    public static function payrollLines(array $slips): array
    {
        $byService = [];
        $credit = ['453' => 0, '432' => 0, '436' => 0, '425' => 0];
        foreach ($slips as $d) {
            $s = $d['slip'] ?? [];
            $service = trim((string) ($d['employee']['role'] ?? '')) ?: 'Sans poste';
            $byService[$service] ??= ['640' => 0, '647' => 0, '661' => 0];
            $byService[$service]['640'] += (int) ($s['gross'] ?? 0) + (int) ($s['severance'] ?? 0);
            $byService[$service]['647'] += (int) ($s['cnssEmployer'] ?? 0) + (int) ($s['workAccident'] ?? 0);
            $byService[$service]['661'] += (int) ($s['tfp'] ?? 0) + (int) ($s['foprolos'] ?? 0);
            $credit['453'] += (int) ($s['cnss'] ?? 0) + (int) ($s['cnssEmployer'] ?? 0) + (int) ($s['workAccident'] ?? 0);
            $credit['432'] += (int) ($s['irpp'] ?? 0) + (int) ($s['css'] ?? 0);
            $credit['436'] += (int) ($s['tfp'] ?? 0) + (int) ($s['foprolos'] ?? 0);
            $credit['425'] += (int) ($s['net'] ?? 0);
        }
        ksort($byService);
        $lines = [];
        foreach ($byService as $service => $amounts) {
            foreach ($amounts as $account => $amount) {
                $lines[] = [(string) $account, $amount, 0, $service];
            }
        }
        foreach ($credit as $account => $amount) {
            $lines[] = [(string) $account, 0, $amount];
        }
        // Écart d'arrondi éventuel : porté sur le net à payer pour garder l'écriture équilibrée
        $gap = array_sum(array_column($lines, 1)) - array_sum(array_column($lines, 2));
        if (0 !== $gap) {
            $lines[] = ['425', max(0, -$gap), max(0, $gap)];
        }

        return $lines;
    }

    /**
     * Balance des comptes : total débit, total crédit et solde de chaque compte mouvementé.
     *
     * @param list<array<string, mixed>> $entries
     *
     * @return list<array{account: string, label: string, class: string, debit: int, credit: int, balance: int}>
     */
    public static function balance(array $entries): array
    {
        $accounts = [];
        foreach ($entries as $e) {
            foreach ($e['lines'] as $l) {
                $a = &$accounts[$l['account']];
                $a ??= ['account' => $l['account'], 'label' => $l['accountLabel'], 'class' => substr($l['account'], 0, 1), 'debit' => 0, 'credit' => 0];
                $a['debit'] += $l['debit'];
                $a['credit'] += $l['credit'];
                unset($a);
            }
        }
        ksort($accounts, \SORT_STRING);

        return array_values(array_map(static fn (array $a) => $a + ['balance' => $a['debit'] - $a['credit']], $accounts));
    }

    /**
     * État de résultat et bilan simplifiés, tirés de la balance.
     *
     * @param list<array<string, mixed>> $balance
     *
     * @return array<string, mixed>
     */
    public static function statements(array $balance): array
    {
        $sum = static fn (callable $f) => array_sum(array_map(static fn (array $a) => $f($a) ? $a['balance'] : 0, $balance));
        $revenue = -$sum(static fn ($a) => '7' === $a['class']);
        $charges = [];
        foreach ($balance as $a) {
            if ('6' === $a['class'] && 0 !== $a['balance']) {
                $charges[] = ['account' => $a['account'], 'label' => $a['label'], 'amount' => $a['balance']];
            }
        }
        $totalCharges = array_sum(array_column($charges, 'amount'));
        $result = $revenue - $totalCharges;

        $assets = [];
        $liabilities = [];
        foreach ($balance as $a) {
            if (\in_array($a['class'], ['6', '7'], true) || 0 === $a['balance']) {
                continue;
            }
            if ($a['balance'] > 0) {
                $assets[] = ['account' => $a['account'], 'label' => $a['label'], 'amount' => $a['balance']];
            } else {
                $liabilities[] = ['account' => $a['account'], 'label' => $a['label'], 'amount' => -$a['balance']];
            }
        }
        $liabilities[] = ['account' => '12', 'label' => $result >= 0 ? 'Résultat de la période (bénéfice)' : 'Résultat de la période (perte)', 'amount' => $result];

        return [
            'income' => ['revenue' => $revenue, 'products' => array_values(array_map(static fn ($a) => ['account' => $a['account'], 'label' => $a['label'], 'amount' => -$a['balance']], array_filter($balance, static fn ($a) => '7' === $a['class']))),
                'charges' => $charges, 'totalCharges' => $totalCharges, 'result' => $result],
            'balanceSheet' => ['assets' => $assets, 'liabilities' => $liabilities,
                'totalAssets' => array_sum(array_column($assets, 'amount')), 'totalLiabilities' => array_sum(array_column($liabilities, 'amount'))],
        ];
    }

    /** @return array<string, string> numéro de compte => libellé (catégories de charges du café comprises) */
    private function accountLabels(Cafe $cafe): array
    {
        $labels = self::ACCOUNTS;
        foreach ($this->em->getRepository(\App\Entity\ExpenseCategory::class)->findBy(['cafe' => $cafe]) as $c) {
            $labels[$c->getAccountCode()] ??= $c->getName();
        }

        return $labels;
    }

    /** @return list<\App\Entity\Invoice> factures payées pendant la période */
    private function paidInvoices(Cafe $cafe, Period $p): array
    {
        return $this->em->createQueryBuilder()->select('i')->from(\App\Entity\Invoice::class, 'i')
            ->where('i.cafe = :cafe AND i.status = :v AND i.paidOn BETWEEN :from AND :to')
            ->setParameters(QueryParams::of(['cafe' => $cafe, 'v' => \App\Enum\DocumentStatus::Validated, 'from' => $p->from, 'to' => $p->to]))
            ->getQuery()->getResult();
    }

    /** @return list<Expense> charges payées pendant la période */
    private function paidExpenses(Cafe $cafe, Period $p): array
    {
        return $this->em->createQueryBuilder()->select('e')->from(Expense::class, 'e')
            ->where('e.cafe = :cafe AND e.paidOn BETWEEN :from AND :to')
            ->setParameters(QueryParams::of(['cafe' => $cafe, 'from' => $p->from, 'to' => $p->to]))
            ->getQuery()->getResult();
    }

    private static function fr(string $date): string
    {
        return (new \DateTimeImmutable($date))->format('d/m/Y');
    }
}
