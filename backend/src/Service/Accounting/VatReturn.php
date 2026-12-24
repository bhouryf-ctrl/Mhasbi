<?php

namespace App\Service\Accounting;

use App\Entity\Cafe;
use App\Entity\CashClosure;
use App\Entity\Expense;
use App\Entity\Invoice;

/**
 * Préparation de la déclaration mensuelle de TVA :
 * TVA collectée par taux (ventes validées, remises partenaires déduites), TVA déductible (factures d'achat
 * et charges), crédit reporté du mois précédent, TVA à payer ou crédit à reporter, et alerte sur les articles
 * vendus à 0 %. Au régime forfaitaire, pas de déclaration mensuelle de TVA.
 *
 * Ce sont des chiffres préparés pour le comptable : ils ne remplacent pas la déclaration officielle.
 */
final class VatReturn
{
    /** Mois regardés en arrière pour reporter un crédit de TVA */
    private const CARRY_MONTHS = 24;

    public function __construct(private readonly AccountingReport $report, private readonly DeclaredMonths $declared)
    {
    }

    public function build(Cafe $cafe, Period $p): array
    {
        $regime = $cafe->getTaxRegime();
        if ('flat' === $regime) {
            return [
                'period' => $p->label(), 'month' => $p->from->format('Y-m'), 'regime' => 'flat', 'applicable' => false,
                'message' => 'Régime forfaitaire : pas de déclaration mensuelle de TVA. Vous payez l\'impôt forfaitaire de l\'année ; la TVA de vos achats ne se récupère pas.',
            ];
        }
        $month = $this->month($cafe, $p);
        $credit = $this->carriedCredit($cafe, $p);
        $declared = $this->declared->find($cafe, $p->from->format('Y-m'));
        // Mois déclaré : les chiffres sont ceux déposés, ils ne bougent plus
        if (null !== $declared) {
            $month['collected'] = $declared->getCollected();
            $month['deductible'] = $declared->getDeductible();
        }
        $balance = $month['collected'] - $month['deductible'] - $credit;
        $due = $p->from->modify('first day of next month');

        return [
            'period' => $p->label(),
            'month' => $p->from->format('Y-m'),
            'regime' => $regime ?? 'unknown',
            'applicable' => true,
            'salesVatRate' => $cafe->getSalesVatRate(),
            'declared' => null === $declared ? null : [
                'declaredAt' => $declared->getDeclaredAt()->format(\DATE_ATOM), 'declaredBy' => $declared->getDeclaredBy(), 'reference' => $declared->getReference(),
                'toPay' => $declared->getToPay(), 'creditToCarry' => $declared->getCreditToCarry(),
            ],
            'byRate' => $month['byRate'],
            'collected' => $month['collected'],
            'deductible' => $month['deductible'],
            'deductibleDetail' => $month['deductibleDetail'],
            'carriedCredit' => $credit,
            'toPay' => max(0, $balance),
            'creditToCarry' => max(0, -$balance),
            'deadline' => [
                'individual' => $due->modify('+14 days')->format('Y-m-d'),
                'company' => $due->modify('+27 days')->format('Y-m-d'),
            ],
            'zeroRated' => $month['zeroRated'],
            'warnings' => array_values(array_filter([
                null === $regime ? 'Indiquez votre régime fiscal (réel ou forfaitaire) dans les réglages.' : null,
                'real' === $regime && null === $cafe->getSalesVatRate() ? 'Choisissez le taux de TVA de vos ventes ci-dessus : les nouveaux articles le prendront.' : null,
                ($month['deductibleDetail']['notDeductible'] ?? 0) > 0 ? sprintf('%s de TVA sur des dépenses sans photo de facture ou sans matricule du fournisseur : non déduite. Ajoutez-les dans « Dépenses » pour la récupérer.', \App\Service\Money::format($month['deductibleDetail']['notDeductible'])) : null,
                [] !== $month['zeroRated'] ? sprintf('%d article(s) vendu(s) sans TVA (0 %%) : vérifiez leur taux dans « Articles et prix ».', \count($month['zeroRated'])) : null,
            ])),
            'notice' => 'Chiffres préparés à partir des ventes et des achats validés, à vérifier avec votre comptable avant de déclarer.',
        ];
    }

    /**
     * Crédit de TVA reporté au début du mois : on refait les mois précédents (24 au plus),
     * chaque crédit s'impute sur le mois suivant.
     */
    public function carriedCredit(Cafe $cafe, Period $p): int
    {
        // Après un mois déclaré, on part du crédit réellement déclaré, sans refaire les mois d'avant
        $last = $this->declared->lastBefore($cafe, $p->from->format('Y-m'));
        $credit = null === $last ? 0 : $last->getCreditToCarry();
        $start = null === $last ? null : new \DateTimeImmutable($last->getMonth().'-01');
        for ($i = self::CARRY_MONTHS; $i >= 1; --$i) {
            $from = $p->from->modify("-$i months");
            if (null !== $start && $from <= $start) {
                continue;
            }
            $m = Period::month($from->format('Y-m'));
            $vat = $this->report->vat($cafe, $m);
            $credit = max(0, $credit + $vat['deductible'] - $vat['collected']);
        }

        return $credit;
    }

    /** @return array{byRate: list<array{rate: int, baseExclTax: int, vat: int, totalInclTax: int}>, collected: int, deductible: int, deductibleDetail: array{invoices: int, expenses: int}, zeroRated: list<array{name: string, amount: int}>} */
    private function month(Cafe $cafe, Period $p): array
    {
        $rates = $this->report->salesByRate($cafe, $p);
        $zero = [];
        foreach ($this->report->closures($cafe, $p) as $closure) {
            foreach ($closure->getLines() as $line) {
                $article = $line->getArticle();
                if (null !== $article && $article->getVatRate() <= 0) {
                    $zero[$article->getName()] = ($zero[$article->getName()] ?? 0) + ($line->getAmount() ?? 0);
                }
            }
        }
        $byRate = [];
        foreach ($rates as $rate => $inclTax) {
            $vat = (int) round($inclTax * $rate / (100 + $rate));
            $byRate[] = ['rate' => $rate, 'baseExclTax' => $inclTax - $vat, 'vat' => $vat, 'totalInclTax' => $inclTax];
        }
        $invoices = array_sum(array_map(static fn (Invoice $i) => $i->getTotalTax() ?? 0, $this->report->invoices($cafe, $p)));
        $expenses = array_sum(array_map(static fn (Expense $e) => $e->getDeductibleVat(), $this->report->expenses($cafe, $p)));
        // TVA payée sur des dépenses sans facture ni matricule : non déductible, comptée dans la charge
        $unproven = array_sum(array_map(static fn (Expense $e) => $e->getVat() - $e->getDeductibleVat(), $this->report->expenses($cafe, $p)));
        arsort($zero);

        return [
            'byRate' => $byRate,
            'collected' => array_sum(array_column($byRate, 'vat')),
            'deductible' => $invoices + $expenses,
            'deductibleDetail' => ['invoices' => $invoices, 'expenses' => $expenses, 'notDeductible' => $unproven],
            'zeroRated' => array_map(static fn ($n, $a) => ['name' => (string) $n, 'amount' => $a], array_keys($zero), array_values($zero)),
        ];
    }
}
