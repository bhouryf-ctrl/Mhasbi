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
        '101' => 'Capital (trésorerie et stock de départ, à confirmer par le comptable)',
        '108' => 'Compte de l\'exploitant (trésorerie et stock de départ)',
        '110' => 'Report à nouveau et résultat des mois précédents',
        '401' => 'Fournisseurs d\'exploitation',
        '411' => 'Clients (ventes à crédit)',
        '425' => 'Personnel – rémunérations dues',
        '432' => 'État – impôts retenus à la source (salaires, loyers, honoraires)',
        '434' => 'État – acomptes provisionnels versés',
        '436' => 'État – TFP et FOPROLOS à payer',
        '437' => 'État – TCL à payer (compte à confirmer)',
        '43661' => 'État – TVA collectée',
        '43662' => 'État – TVA déductible',
        '453' => 'Sécurité sociale (CNSS)',
        '455' => 'Associés – comptes courants (apports et retraits de l\'exploitant)',
        '531' => 'Caisse',
        '532' => 'Banque',
        '607' => 'Achats de marchandises',
        '6037' => 'Variation des stocks de marchandises',
        '37' => 'Stocks de marchandises',
        '640' => 'Salaires et compléments de salaires',
        '647' => 'Charges sociales légales',
        '66' => 'Impôts et taxes (TCL)',
        '661' => 'Impôts et taxes sur rémunérations',
        '663' => 'Droits de timbre',
        '706' => 'Ventes (restauration et boissons)',
    ];

    public const JOURNALS = ['AN' => 'À nouveaux (soldes reportés)', 'VT' => 'Ventes', 'AC' => 'Achats', 'OD' => 'Charges et opérations diverses', 'PA' => 'Paie', 'TR' => 'Trésorerie'];

    public const CLASSES = [
        '1' => 'Capitaux propres et passifs non courants', '2' => 'Actifs non courants', '3' => 'Stocks', '4' => 'Tiers',
        '5' => 'Trésorerie', '6' => 'Charges', '7' => 'Produits',
    ];

    public function __construct(
        private readonly EntityManagerInterface $em,
        private readonly AccountingReport $report,
        private readonly \App\Service\Stock\StockValuator $valuator,
    ) {
    }

    /** Valeur du stock à la fin d'un jour : la valeur d'aujourd'hui, moins les mouvements faits après ce jour */
    public function stockValueAt(Cafe $cafe, \DateTimeImmutable $day): int
    {
        $now = 0;
        foreach ($this->em->getRepository(\App\Entity\Product::class)->findBy(['cafe' => $cafe]) as $product) {
            $now += $this->valuator->stockValue($product, $cafe->getValuationMethod());
        }
        $after = (int) $this->em->createQuery('SELECT COALESCE(SUM(m.value), 0) FROM App\Entity\StockMovement m WHERE m.cafe = :cafe AND m.occurredOn > :day')
            ->setParameters(['cafe' => $cafe, 'day' => $day])->getSingleScalarResult();

        return max(0, $now - $after);
    }

    /** Compte des apports de départ : 108 pour une personne physique ; 101 pour une société ou tant que la forme n'est pas renseignée */
    private static function ownerAccount(Cafe $cafe): string
    {
        return 'individual' === $cafe->getLegalForm() ? '108' : '101';
    }

    /** Valeur du stock de départ des produits suivis pour la première fois pendant ces jours */
    private function openingStock(Cafe $cafe, \DateTimeImmutable $from, \DateTimeImmutable $to): int
    {
        return (int) $this->em->createQuery('SELECT COALESCE(SUM(m.value), 0) FROM App\Entity\StockMovement m WHERE m.cafe = :cafe AND m.type = :type AND m.cancelled = false AND m.occurredOn BETWEEN :from AND :to')
            ->setParameters(['cafe' => $cafe, 'type' => \App\Enum\MovementType::Opening, 'from' => $from, 'to' => $to])->getSingleScalarResult();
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
    public function entries(Cafe $cafe, Period $p, ?callable $payslips = null, bool $withOpening = true): array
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
        // Régime forfaitaire : pas de TVA à déclarer ni à récupérer ; ventes et charges sont comptées TTC
        $flat = 'flat' === $cafe->getTaxRegime();

        // Ventes : une écriture par clôture de caisse validée
        foreach ($this->report->salesJournal($cafe, $p) as $s) {
            $card = min((int) ($s['card'] ?? 0), $s['totalInclTax']);
            $credit = min((int) ($s['credit'] ?? 0), $s['totalInclTax'] - $card);
            $add('VT', new \DateTimeImmutable($s['date']), 'CAISSE-'.$s['date'].'-'.$s['register'], 'Ventes du '.self::fr($s['date']).' ('.$s['register'].')', [
                ['531', $s['totalInclTax'] - $card - $credit, 0],
                ['532', $card, 0],
                ['411', $credit, 0],
                ['706', 0, $flat ? $s['totalInclTax'] : $s['totalExclTax']],
                ['43661', 0, $flat ? 0 : $s['vat']],
            ]);
        }

        // Achats : facture validée (au fournisseur), puis son paiement
        foreach ($this->report->invoices($cafe, $p) as $i) {
            $excl = (int) ($i->getTotalExclTax() ?? 0);
            $vat = (int) ($i->getTotalTax() ?? 0);
            $stamp = $i->getStampDuty();
            $total = (int) ($i->getTotalInclTax() ?? $excl + $vat + $stamp);
            if ($flat) {
                $vat = 0;
            }
            $excl = $total - $vat - $stamp; // le TTC fait foi
            $account = $i->isOverhead() ? ($i->getCategory()?->getAccountCode() ?? '607') : '607';
            $supplier = $i->getSupplier()?->getName() ?? $i->getReadSupplierName() ?? 'Fournisseur';
            $ref = 'FACT-'.($i->getNumber() ?? $i->getId());
            $add('AC', $i->getIssuedOn(), $ref, 'Facture '.$supplier.($i->getNumber() ? ' n° '.$i->getNumber() : ''), [
                [$account, $excl, 0], ['43662', $vat, 0], ['663', $stamp, 0], ['401', 0, $total],
            ]);
        }
        foreach ($this->paidInvoices($cafe, $p) as $i) {
            $total = $i->getSettledRest();
            $supplier = $i->getSupplier()?->getName() ?? $i->getReadSupplierName() ?? 'Fournisseur';
            $add('TR', $i->getPaidOn(), 'REG-FACT-'.($i->getNumber() ?? $i->getId()), 'Paiement '.$supplier, [['401', $total, 0], [$treasury($i->getPaymentMethod()), 0, $total]]);
        }

        // Facture payée en plusieurs fois : chaque paiement solde sa part de la dette
        foreach ($this->invoicePayments($cafe, $p) as $pay) {
            $i = $pay->getInvoice();
            $supplier = $i->getSupplier()?->getName() ?? $i->getReadSupplierName() ?? 'Fournisseur';
            $add('TR', $pay->getPaidOn(), 'REG-FACT-'.($i->getNumber() ?? $i->getId()), 'Paiement '.$supplier, [['401', $pay->getAmount(), 0], [$treasury($pay->getMethod()), 0, $pay->getAmount()]]);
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
                [$e->getCategory()->getAccountCode(), $flat ? $e->getAmountInclTax() : $e->getChargeAmount(), 0], ['43662', $flat ? 0 : $e->getDeductibleVat(), 0], ['401', 0, $e->getAmountInclTax()],
            ]);
        }
        foreach ($this->paidExpenses($cafe, $p) as $e) {
            if (isset($salaryExpenses[$e->getId()])) {
                continue;
            }
            // Retenue à la source : le bénéficiaire reçoit le net, la retenue est due à l'État (compte 432, à confirmer)
            $add('TR', $e->getPaidOn(), 'REG-CHG-'.$e->getId(), 'Paiement '.$e->getLabel(), [['401', $e->getAmountInclTax(), 0], [$treasury($e->getPaymentMethod()), 0, $e->getAmountPaid()],
                ...($e->getWithholding() > 0 ? [['432', 0, $e->getWithholding()]] : [])]);
        }

        // Variation de stock (norme NC 04) : à chaque fin de mois, le stock restant passe à l'actif (37)
        // et l'écart avec le mois d'avant corrige les achats (6037), d'après la valeur calculée par Mhasbi
        $today = new \DateTimeImmutable('today');
        for ($m = $p->from->modify('first day of this month'); $m <= $p->to && $m <= $today; $m = $m->modify('+1 month')) {
            $end = min($m->modify('last day of this month'), $today);
            // Le stock de départ est un apport de l'exploitant (108 ou 101), pas une baisse des achats
            $opening = $this->openingStock($cafe, $m, $end);
            if (0 !== $opening) {
                $add('OD', $end, 'STK-DEPART-'.$m->format('Y-m'), 'Stock de départ de '.$m->format('m/Y'), [['37', $opening, 0], [self::ownerAccount($cafe), 0, $opening]]);
            }
            $variation = $this->stockValueAt($cafe, $end) - $this->stockValueAt($cafe, $m->modify('-1 day')) - $opening;
            if (0 !== $variation) {
                $add('OD', $end, 'STK-'.$m->format('Y-m'), 'Variation de stock de '.$m->format('m/Y'), $variation > 0
                    ? [['37', $variation, 0], ['6037', 0, $variation]]
                    : [['6037', -$variation, 0], ['37', 0, -$variation]]);
            }
        }

        // TCL du mois (régime réel) : 0,2 % des ventes TTC, due à la commune avec la déclaration mensuelle (compte à confirmer)
        if ('real' === $cafe->getTaxRegime()) {
            for ($m = $p->from->modify('first day of this month'); $m <= $p->to && $m <= new \DateTimeImmutable('today'); $m = $m->modify('+1 month')) {
                $tcl = (int) round(array_sum($this->report->salesByRate($cafe, Period::month($m->format('Y-m')))) * TaxObligations::TCL_RATE);
                if ($tcl > 0) {
                    $add('OD', $m->modify('last day of this month'), 'TCL-'.$m->format('Y-m'), 'TCL de '.$m->format('m/Y'), [['66', $tcl, 0], ['437', 0, $tcl]]);
                }
            }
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
                .(null !== $payslips ? ' : les salaires de ces mois sont estimés. Clôturez-les dans Ressources humaines, Préparation de la paie.' : ' : seuls les salaires versés sont comptés.');
        }

        // Crédits clients remboursés : ils soldent le compte client (411)
        $repaid = $this->em->createQueryBuilder()->select('r')->from(\App\Entity\CustomerPayment::class, 'r')
            ->where('r.cafe = :cafe AND r.paidOn BETWEEN :from AND :to')
            ->setParameters(QueryParams::of(['cafe' => $cafe, 'from' => $p->from, 'to' => $p->to]))->getQuery()->getResult();
        foreach ($repaid as $r) {
            $add('TR', $r->getPaidOn(), 'CLI-'.$r->getId(), 'Crédit remboursé par '.$r->getCustomer()->getName(), [['cash' === $r->getMethod() ? '531' : '532', $r->getAmount(), 0], ['411', 0, $r->getAmount()]]);
        }

        // Virements entre caisse et banque, apports et retraits de l'exploitant
        $transfers = $this->em->createQueryBuilder()->select('t')->from(TreasuryTransfer::class, 't')
            ->where('t.cafe = :cafe AND t.date BETWEEN :from AND :to')
            ->setParameters(QueryParams::of(['cafe' => $cafe, 'from' => $p->from, 'to' => $p->to]))->orderBy('t.date')->getQuery()->getResult();
        $code = static fn (?TreasuryAccount $a) => null === $a ? '455' : (TreasuryAccount::Cash === $a ? '531' : '532');
        foreach ($transfers as $t) {
            $add('TR', $t->getDate(), 'VIR-'.$t->getId(), $t->getLabel(), [[$code($t->getToAccount()), $t->getAmount(), 0], [$code($t->getFromAccount()), 0, $t->getAmount()]]);
        }

        if ($withOpening) {
            $this->opening($cafe, $p, $payslips, $add);
        }

        // Fin de chaque mois écoulé : la TVA déductible est imputée sur la TVA collectée. Le compte 43661 montre alors
        // la TVA restant à payer (crédit) ou le crédit de TVA à reporter (débit) ; « J'ai payé la TVA » le solde.
        $deductible = [];
        foreach ($entries as $e) {
            foreach ($e['lines'] as $l) {
                if ('43662' === $l['account']) {
                    $deductible[substr($e['date'], 0, 7)] = ($deductible[substr($e['date'], 0, 7)] ?? 0) + $l['debit'] - $l['credit'];
                }
            }
        }
        foreach ($deductible as $month => $amount) {
            $last = (new \DateTimeImmutable($month.'-01'))->modify('last day of this month');
            if ($amount > 0 && $last <= $p->to && $last < $today) {
                $add('OD', $last, 'TVA-'.$month, 'Imputation de la TVA déductible de '.$last->format('m/Y'), [['43661', $amount, 0], ['43662', 0, $amount]]);
            }
        }

        usort($entries, static fn (array $a, array $b) => [$a['date'], array_search($a['journal'], array_keys(self::JOURNALS), true), $a['ref']]
            <=> [$b['date'], array_search($b['journal'], array_keys(self::JOURNALS), true), $b['ref']]);
        foreach ($entries as $n => &$entry) {
            $entry['number'] = $n + 1;
        }

        if ($withOpening) {
            $warnings = [...$warnings, ...self::impossibleBalances(self::balance($entries))];
        }

        return ['entries' => $entries, 'warnings' => $warnings];
    }

    /**
     * Soldes qu'un comptable refuserait : caisse négative, banque à découvert, fournisseurs qu'on aurait trop payés.
     *
     * @param list<array{account: string, balance: int}> $balance
     *
     * @return list<string>
     */
    public static function impossibleBalances(array $balance): array
    {
        $by = array_column($balance, 'balance', 'account');
        $dt = static fn (int $m) => number_format(abs($m) / 1000, 3, ',', ' ').' DT';
        $warnings = [];
        if (($by['531'] ?? 0) < 0) {
            $warnings[] = sprintf('Solde impossible : la caisse est négative (%s). Une sortie d\'espèces a sans doute été notée sans l\'entrée correspondante, ou le solde de départ de la caisse manque (Banque et caisse).', $dt($by['531']));
        }
        if (($by['532'] ?? 0) < 0) {
            $warnings[] = sprintf('La banque est à découvert de %s. Si ce n\'est pas le cas sur votre relevé, vérifiez le solde de départ (Banque et caisse) et les paiements par carte ou virement.', $dt($by['532']));
        }
        if (($by['401'] ?? 0) > 0) {
            $warnings[] = sprintf('Les fournisseurs semblent avoir été trop payés (%s) : une facture payée manque sans doute, ou une dette existait avant le début du suivi.', $dt($by['401']));
        }

        return $warnings;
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
    /**
     * Soldes au début de la période : la trésorerie de départ saisie dans Banque et caisse (contrepartie 108 ou 101),
     * puis tous les mouvements antérieurs (comptes de bilan reportés ; charges et produits passés en 110).
     */
    private function opening(Cafe $cafe, Period $p, ?callable $payslips, callable $add): void
    {
        $startsOn = $cafe->getTreasuryStartsOn()->setTime(0, 0);
        $treasury = static fn (int $cash, int $bank): array => [
            ['531', max(0, $cash), max(0, -$cash)], ['532', max(0, $bank), max(0, -$bank)], [self::ownerAccount($cafe), max(0, -($cash + $bank)), max(0, $cash + $bank)],
        ];
        $lines = [];
        if ($startsOn < $p->from) {
            $lines = $treasury($cafe->getOpeningCash(), $cafe->getOpeningBank());
        } elseif ($startsOn <= $p->to) {
            $add('AN', $startsOn, 'AN-TRESO', 'Trésorerie de départ (Banque et caisse)', $treasury($cafe->getOpeningCash(), $cafe->getOpeningBank()));
        }
        $first = $this->historyStart($cafe);
        if (null !== $first && $first < $p->from) {
            $prior = $this->entries($cafe, Period::between($first, $p->from->modify('-1 day')), $payslips, false);
            $result = 0;
            foreach (self::balance($prior['entries']) as $b) {
                if (\in_array($b['class'], ['6', '7'], true)) {
                    $result += $b['balance'];
                } elseif (0 !== $b['balance']) {
                    $lines[] = [$b['account'], max(0, $b['balance']), max(0, -$b['balance'])];
                }
            }
            $lines[] = ['110', max(0, $result), max(0, -$result)];
        }
        $add('AN', $p->from, 'AN-'.$p->from->format('Y-m'), 'Soldes reportés au '.$p->from->format('d/m/Y'), $lines);
    }

    /** Date du plus ancien document du café (vente, facture, charge, virement), null s'il n'y en a pas. */
    private function historyStart(Cafe $cafe): ?\DateTimeImmutable
    {
        $dates = [];
        foreach ([[\App\Entity\CashClosure::class, 'businessDate'], [\App\Entity\Invoice::class, 'issuedOn'], [\App\Entity\Expense::class, 'incurredOn'], [TreasuryTransfer::class, 'date']] as [$class, $field]) {
            $min = $this->em->createQueryBuilder()->select(sprintf('MIN(x.%s)', $field))->from($class, 'x')->where('x.cafe = :cafe')->setParameter('cafe', $cafe)->getQuery()->getSingleScalarResult();
            if (null !== $min) {
                $dates[] = new \DateTimeImmutable((string) $min);
            }
        }
        $month = $this->em->createQueryBuilder()->select('MIN(c.month)')->from(ClosedPayslip::class, 'c')->where('c.cafe = :cafe')->setParameter('cafe', $cafe)->getQuery()->getSingleScalarResult();
        if (null !== $month) {
            $dates[] = new \DateTimeImmutable($month.'-01');
        }

        return [] === $dates ? null : min($dates)->setTime(0, 0);
    }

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

    /** @return list<\App\Entity\InvoicePayment> paiements de factures notés un par un pendant la période */
    private function invoicePayments(Cafe $cafe, Period $p): array
    {
        return $this->em->createQueryBuilder()->select('p', 'i')->from(\App\Entity\InvoicePayment::class, 'p')->join('p.invoice', 'i')
            ->where('i.cafe = :cafe AND i.status = :v AND p.paidOn BETWEEN :from AND :to')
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
