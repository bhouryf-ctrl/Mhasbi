<?php

namespace App\Service\Accounting;

use App\Entity\Cafe;
use App\Entity\Expense;
use App\Entity\Invoice;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Autres obligations fiscales du café, à côté de la TVA : retenues à la source sur loyers et honoraires,
 * factures d'au moins 1 000 DT TTC (retenue de 1 %), TCL, acomptes provisionnels, et calendrier des échéances.
 * Taux et dates habituels, à faire valider chaque année par le comptable (loi de finances en vigueur).
 */
final class TaxObligations
{
    /** TCL : 0,2 % du chiffre d'affaires brut (TTC), à vérifier (minimum et plafond selon le Code de la fiscalité locale) */
    public const TCL_RATE = 0.002;

    /** Retenue de 1 % sur les achats d'au moins 1 000 DT TTC */
    public const BIG_PURCHASE = 1_000_000;
    public const BIG_PURCHASE_RATE = 1.0;

    /** Acomptes provisionnels : 3 × 30 % de l'impôt de l'an passé */
    public const ADVANCE_SHARE = 0.30;

    public function __construct(private readonly EntityManagerInterface $em, private readonly AccountingReport $report)
    {
    }

    /** Retenues du mois : celles gardées sur les paiements (loyer, honoraires), et les grosses factures à vérifier */
    public function withholdings(Cafe $cafe, string $month): array
    {
        $p = Period::month($month);
        /** @var list<Expense> $paid */
        $paid = $this->em->createQuery('SELECT e FROM App\Entity\Expense e WHERE e.cafe = :cafe AND e.withholding > 0 AND e.paidOn >= :from AND e.paidOn <= :to ORDER BY e.paidOn ASC')
            ->setParameters(['cafe' => $cafe, 'from' => $p->from, 'to' => $p->to])->getResult();
        $items = array_map(static fn (Expense $e) => [
            'expenseId' => $e->getId(),
            'label' => $e->getLabel(),
            'category' => $e->getCategory()->getName(),
            'paidOn' => $e->getPaidOn()?->format('Y-m-d'),
            'gross' => $e->getAmountInclTax(),
            'rate' => $e->getWithholdingRate(),
            'withholding' => $e->getWithholding(),
            'net' => $e->getAmountPaid(),
        ], $paid);

        // Factures de marchandises d'au moins 1 000 DT TTC : 1 % à retenir au paiement du fournisseur (au régime réel)
        $invoices = [];
        if ('real' === $cafe->getTaxRegime()) {
            /** @var list<Invoice> $list */
            $list = $this->em->createQuery('SELECT i FROM App\Entity\Invoice i WHERE i.cafe = :cafe AND i.status = :validated AND i.issuedOn >= :from AND i.issuedOn <= :to AND i.totalInclTax >= :min ORDER BY i.issuedOn ASC')
                ->setParameters(['cafe' => $cafe, 'validated' => \App\Enum\DocumentStatus::Validated, 'from' => $p->from, 'to' => $p->to, 'min' => self::BIG_PURCHASE])->getResult();
            foreach ($list as $i) {
                $invoices[] = [
                    'invoiceId' => $i->getId(),
                    'supplier' => $i->getSupplier()?->getName(),
                    'supplierTaxId' => $i->getSupplier()?->getTaxId(),
                    'number' => $i->getNumber(),
                    'issuedOn' => $i->getIssuedOn()?->format('Y-m-d'),
                    'gross' => (int) $i->getTotalInclTax(),
                    'rate' => self::BIG_PURCHASE_RATE,
                    'withholding' => (int) round((int) $i->getTotalInclTax() * self::BIG_PURCHASE_RATE / 100),
                ];
            }
        }

        return [
            'month' => $month,
            'items' => $items,
            'total' => array_sum(array_column($items, 'withholding')),
            'bigInvoices' => $invoices,
            'bigInvoicesTotal' => array_sum(array_column($invoices, 'withholding')),
            'deadline' => $this->monthlyDeadline($cafe, $month),
            'notice' => 'Taux habituels (loyer 10 %, honoraires 3 % ou 10 %, achats d\'au moins 1 000 DT TTC 1 %) à faire valider par votre comptable selon la loi de finances en vigueur. Remettez un certificat de retenue à chaque bénéficiaire.',
        ];
    }

    /** TCL du mois : 0,2 % des ventes TTC (régime réel ; au forfait, elle est comprise dans l'impôt forfaitaire, à vérifier) */
    public function tcl(Cafe $cafe, string $month): array
    {
        $sales = array_sum($this->report->salesByRate($cafe, Period::month($month)));

        return [
            'month' => $month,
            'sales' => $sales,
            'rate' => self::TCL_RATE * 100,
            'amount' => 'real' === $cafe->getTaxRegime() ? (int) round($sales * self::TCL_RATE) : 0,
            'applies' => 'real' === $cafe->getTaxRegime(),
            'deadline' => $this->monthlyDeadline($cafe, $month),
        ];
    }

    /** Acomptes provisionnels de l'année : 30 % de l'impôt de l'an passé, trois fois */
    public function advances(Cafe $cafe, int $year): array
    {
        $tax = $cafe->getLastYearTax();
        $day = 'company' === $cafe->getLegalForm() ? 28 : 25;
        $dates = [sprintf('%d-06-%02d', $year, $day), sprintf('%d-09-%02d', $year, $day), sprintf('%d-12-%02d', $year, $day)];

        return [
            'year' => $year,
            'lastYearTax' => $tax,
            'each' => null === $tax ? null : (int) round($tax * self::ADVANCE_SHARE),
            'dates' => $dates,
        ];
    }

    /**
     * Calendrier des échéances des 12 prochains mois, dates habituelles à vérifier chaque année :
     * déclaration mensuelle (TVA, retenues, TCL, TFP, FOPROLOS), CNSS du trimestre, acomptes provisionnels,
     * déclaration d'employeur, déclaration annuelle de l'impôt et dépôt des états financiers.
     *
     * @return list<array{date: string, kind: string, label: string, amount: ?int, period: string}>
     */
    public function calendar(Cafe $cafe, \DateTimeImmutable $today): array
    {
        $company = 'company' === $cafe->getLegalForm();
        $events = [];
        $start = $today->modify('first day of this month');
        for ($i = 0; $i < 12; ++$i) {
            $m = $start->modify("+$i months");
            $declared = $m->modify('-1 month');
            $events[] = ['date' => $m->format('Y-m-').($company ? '28' : '15'), 'kind' => 'monthly',
                'label' => 'Déclaration mensuelle de '.self::monthName($declared).' : TVA, retenues à la source, TCL, TFP et FOPROLOS',
                'amount' => null, 'period' => $declared->format('Y-m')];
            // CNSS : le trimestre se déclare et se paie dans les 15 jours qui suivent (janvier, avril, juillet, octobre)
            if (\in_array((int) $m->format('n'), [1, 4, 7, 10], true)) {
                $q = intdiv((int) $declared->format('n') - 1, 3) + 1;
                $events[] = ['date' => $m->format('Y-m-15'), 'kind' => 'cnss', 'label' => sprintf('CNSS du %de trimestre %s', $q, $declared->format('Y')), 'amount' => null, 'period' => $declared->format('Y').'-T'.$q];
            }
        }
        foreach ([(int) $today->format('Y'), (int) $today->format('Y') + 1] as $year) {
            $advances = $this->advances($cafe, $year);
            foreach ($advances['dates'] as $n => $date) {
                $events[] = ['date' => $date, 'kind' => 'advance_tax', 'label' => sprintf('Acompte provisionnel n° %d (30 %% de l\'impôt %d)', $n + 1, $year - 1), 'amount' => $advances['each'], 'period' => (string) $year];
            }
            $events[] = ['date' => $year.'-02-28', 'kind' => 'annual', 'label' => 'Déclaration d\'employeur de '.($year - 1).' (salaires et retenues de l\'année)', 'amount' => null, 'period' => (string) ($year - 1)];
            $events[] = $company
                ? ['date' => $year.'-03-25', 'kind' => 'annual', 'label' => 'Déclaration de l\'impôt sur les sociétés '.($year - 1).' et dépôt des états financiers', 'amount' => null, 'period' => (string) ($year - 1)]
                : ['date' => $year.'-05-25', 'kind' => 'annual', 'label' => 'Déclaration annuelle de l\'impôt sur le revenu '.($year - 1), 'amount' => null, 'period' => (string) ($year - 1)];
        }
        $from = $today->format('Y-m-d');
        $to = $today->modify('+12 months')->format('Y-m-d');
        $events = array_values(array_filter($events, static fn ($e) => $e['date'] >= $from && $e['date'] <= $to));
        usort($events, static fn ($a, $b) => [$a['date'], $a['kind']] <=> [$b['date'], $b['kind']]);

        return $events;
    }

    /** Date limite de la déclaration du mois : le 15 (personne physique) ou le 28 (société) du mois suivant */
    private function monthlyDeadline(Cafe $cafe, string $month): array
    {
        $next = (new \DateTimeImmutable($month.'-01'))->modify('+1 month');

        return match ($cafe->getLegalForm()) {
            'individual' => ['date' => $next->format('Y-m-15')],
            'company' => ['date' => $next->format('Y-m-28')],
            default => ['individual' => $next->format('Y-m-15'), 'company' => $next->format('Y-m-28')],
        };
    }

    private static function monthName(\DateTimeImmutable $m): string
    {
        return ['', 'janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre'][(int) $m->format('n')].' '.$m->format('Y');
    }
}
