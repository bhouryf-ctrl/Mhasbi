<?php

namespace App\Service\Accounting;

use App\Entity\Article;
use App\Entity\Cafe;
use App\Entity\CashClosure;
use App\Entity\Employee;
use App\Entity\Expense;
use App\Entity\Invoice;
use App\Entity\Payroll;
use App\Entity\SalaryPayment;
use App\Enum\DocumentStatus;
use App\Enum\MovementType;
use App\Repository\ArticleRepository;
use App\Repository\QueryParams;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Comptabilité simplifiée d'une période, à partir des documents validés :
 * journaux, TVA, compte de résultat simplifié et coût matière. Montants en millimes.
 *
 * L'application prépare les chiffres ; elle ne remplace ni le comptable ni un logiciel officiel.
 */
final class AccountingReport
{
    public function __construct(
        private readonly EntityManagerInterface $em,
        private readonly ArticleRepository $articles,
    ) {
    }

    /** @return list<CashClosure> */
    public function closures(Cafe $cafe, Period $p): array
    {
        // Ventes, articles et recettes chargés d'un coup : une requête par clôture et par article rendait l'accueil lent
        $this->articles->warmUp($cafe);

        return $this->em->createQueryBuilder()->select('c', 'l')->from(CashClosure::class, 'c')->leftJoin('c.lines', 'l')
            ->where('c.cafe = :cafe AND c.status = :v AND c.ticketCheck IS NULL AND c.businessDate BETWEEN :from AND :to')
            ->setParameters(QueryParams::of(['cafe' => $cafe, 'v' => DocumentStatus::Validated, 'from' => $p->from, 'to' => $p->to]))
            ->orderBy('c.businessDate')->addOrderBy('c.register')
            ->getQuery()->getResult();
    }

    /** @return list<Invoice> */
    public function invoices(Cafe $cafe, Period $p): array
    {
        return $this->em->createQueryBuilder()->select('i')->from(Invoice::class, 'i')
            ->where('i.cafe = :cafe AND i.status = :v AND i.issuedOn BETWEEN :from AND :to')
            ->setParameters(QueryParams::of(['cafe' => $cafe, 'v' => DocumentStatus::Validated, 'from' => $p->from, 'to' => $p->to]))
            ->orderBy('i.issuedOn')->addOrderBy('i.id')
            ->getQuery()->getResult();
    }

    /** @return list<Expense> */
    public function expenses(Cafe $cafe, Period $p): array
    {
        return $this->em->createQueryBuilder()->select('e')->from(Expense::class, 'e')
            ->where('e.cafe = :cafe AND e.incurredOn BETWEEN :from AND :to')
            ->setParameters(QueryParams::of(['cafe' => $cafe, 'from' => $p->from, 'to' => $p->to]))
            ->orderBy('e.incurredOn')->addOrderBy('e.id')
            ->getQuery()->getResult();
    }

    /**
     * TVA collectée sur une clôture : chaque vente porte son taux, celui de l'article au moment de la vente.
     * Le montant TTC est celui du bordereau, ou à défaut quantité × prix de vente.
     */
    public function closureVat(CashClosure $closure): int
    {
        $vat = 0;
        foreach ($this->closureByRate($closure) as $rate => $inclTax) {
            $vat += (int) round($inclTax * $rate / (100 + $rate));
        }

        return $vat;
    }

    /**
     * Ventes TTC d'une clôture par taux de TVA, remises partenaires déduites au prorata : le seul calcul de la TVA collectée,
     * utilisé par la déclaration, les états du mois, l'export et la comptabilité.
     *
     * @return array<int, int> taux => TTC
     */
    public function closureByRate(CashClosure $c): array
    {
        $gross = $c->getTotalCollected() ?? 0;
        $net = $c->getNetCollected() ?? 0;
        $out = [];
        foreach ($c->getLines() as $line) {
            $article = $line->getArticle();
            $rate = $line->getVatRate();
            $amount = $line->getAmount() ?? $line->getQuantity() * ($article?->getSalePrice() ?? 0);
            $out[$rate] = ($out[$rate] ?? 0) + $amount;
        }
        if ($gross > 0 && $net !== $gross) {
            foreach ($out as $rate => $a) {
                $out[$rate] = intdiv($a * $net + intdiv($gross, 2), $gross);
            }
        }

        return $out;
    }

    /** @return array<int, int> ventes TTC du mois par taux */
    public function salesByRate(Cafe $cafe, Period $p): array
    {
        $rates = [];
        foreach ($this->closures($cafe, $p) as $closure) {
            foreach ($this->closureByRate($closure) as $rate => $inclTax) {
                $rates[$rate] = ($rates[$rate] ?? 0) + $inclTax;
            }
        }
        ksort($rates);

        return $rates;
    }

    /** @return list<array<string, mixed>> une ligne par clôture */
    public function salesJournal(Cafe $cafe, Period $p): array
    {
        return array_map(function (CashClosure $c): array {
            // Chiffre d'affaires net des remises partenaires ; la TVA est déjà calculée sur le net
            $total = $c->getNetCollected() ?? 0;
            $vat = $this->closureVat($c);

            return [
                'date' => $c->getBusinessDate()->format('Y-m-d'),
                'register' => $c->getRegister(),
                'totalInclTax' => $total,
                'vat' => $vat,
                'totalExclTax' => $total - $vat,
                'cash' => $c->getCashAmount(),
                'card' => $c->getCardAmount(),
                // Additions de tables pas réglées : une créance client (411), pas des espèces
                'credit' => $c->getCreditAmount() + $c->getOpenAmount(),
                'partnerDiscount' => $c->getPartnerDiscount(),
            ];
        }, $this->closures($cafe, $p));
    }

    /** @return list<array<string, mixed>> une ligne par facture validée */
    public function purchaseJournal(Cafe $cafe, Period $p): array
    {
        return array_map(static fn (Invoice $i): array => [
            'id' => $i->getId(),
            'date' => $i->getIssuedOn()->format('Y-m-d'),
            'supplier' => $i->getSupplier()?->getName(),
            'number' => $i->getNumber(),
            'kind' => $i->getKind()->value,
            'category' => $i->isOverhead() ? $i->getCategory()?->getName() : 'Achats de marchandises',
            'accountCode' => $i->isOverhead() ? $i->getCategory()?->getAccountCode() : null,
            'totalExclTax' => self::exclTax($i),
            'vat' => $i->getTotalTax() ?? 0,
            'stampDuty' => $i->getStampDuty(),
            'totalInclTax' => $i->getTotalInclTax() ?? self::exclTax($i) + ($i->getTotalTax() ?? 0) + $i->getStampDuty(),
            'dueDate' => $i->getDueDate()?->format('Y-m-d'),
            'paidOn' => $i->getPaidOn()?->format('Y-m-d'),
            'paymentMethod' => $i->getPaymentMethod()?->value,
            'paidAmount' => $i->getPaidAmount(),
            'remaining' => $i->getRemaining(),
        ], $this->invoices($cafe, $p));
    }

    /** @return list<array<string, mixed>> */
    public function expenseJournal(Cafe $cafe, Period $p): array
    {
        return array_map(static fn (Expense $e): array => [
            'id' => $e->getId(),
            'date' => $e->getIncurredOn()->format('Y-m-d'),
            'label' => $e->getLabel(),
            'category' => $e->getCategory()->getName(),
            'accountCode' => $e->getCategory()->getAccountCode(),
            'operating' => $e->getCategory()->isOperatingExpense(),
            'totalExclTax' => $e->getAmountExclTax(),
            'vat' => $e->getVat(),
            'deductibleVat' => $e->getDeductibleVat(),
            'totalInclTax' => $e->getAmountInclTax(),
            'dueDate' => $e->getDueDate()?->format('Y-m-d'),
            'paidOn' => $e->getPaidOn()?->format('Y-m-d'),
            'paymentMethod' => $e->getPaymentMethod()?->value,
        ], $this->expenses($cafe, $p));
    }

    /** @return array{collected: int, deductible: int, due: int} */
    public function vat(Cafe $cafe, Period $p): array
    {
        $collected = 0;
        foreach ($this->salesByRate($cafe, $p) as $rate => $inclTax) {
            $collected += (int) round($inclTax * $rate / (100 + $rate));
        }
        $deductible = array_sum(array_map(static fn (Invoice $i) => $i->getTotalTax() ?? 0, $this->invoices($cafe, $p)))
            + array_sum(array_map(static fn (Expense $e) => $e->getDeductibleVat(), $this->expenses($cafe, $p)));

        return ['collected' => $collected, 'deductible' => $deductible, 'due' => $collected - $deductible];
    }

    /**
     * Coût des marchandises vendues : sorties valorisées par les ventes, les pertes et les écarts d'inventaire.
     * Le stock de départ n'y entre pas : il était déjà là, ce n'est ni un achat ni un gain.
     *
     * @return array{sales: int, losses: int, inventory: int, total: int}
     */
    public function costOfGoodsSold(Cafe $cafe, Period $p): array
    {
        $rows = $this->em->getConnection()->fetchAllKeyValue(
            'SELECT type, -SUM(value) FROM stock_movement
              WHERE cafe_id = :cafe AND type IN (:sale, :loss, :inv) AND occurred_on BETWEEN :from AND :to GROUP BY type',
            ['cafe' => $cafe->getId(), 'sale' => MovementType::Sale->value, 'loss' => MovementType::Loss->value,
                'inv' => MovementType::Inventory->value, 'from' => $p->from->format('Y-m-d'), 'to' => $p->to->format('Y-m-d')],
        );
        $sales = (int) ($rows[MovementType::Sale->value] ?? 0);
        $losses = (int) ($rows[MovementType::Loss->value] ?? 0);
        $inventory = (int) ($rows[MovementType::Inventory->value] ?? 0);

        return ['sales' => $sales, 'losses' => $losses, 'inventory' => $inventory, 'total' => $sales + $losses + $inventory];
    }

    /**
     * Compte de résultat simplifié : CA HT − coût des marchandises vendues = marge brute ;
     * marge brute − frais généraux = résultat.
     *
     * @return array<string, mixed>
     */
    /**
     * @param (callable(string): ?int)|null $payrollCost coût employeur des bulletins du mois (salaires, CNSS patronale, TFP, FOPROLOS)
     */
    public function incomeStatement(Cafe $cafe, Period $p, ?callable $payrollCost = null): array
    {
        $sales = $this->salesJournal($cafe, $p);
        $revenue = array_sum(array_column($sales, 'totalExclTax'));
        $cogs = $this->costOfGoodsSold($cafe, $p);
        $gross = $revenue - $cogs['total'];

        $overhead = [];
        $add = static function (string $category, int $amount) use (&$overhead): void {
            $overhead[$category] = ($overhead[$category] ?? 0) + $amount;
        };
        foreach ($this->invoices($cafe, $p) as $invoice) {
            if ($invoice->isOverhead()) {
                $add($invoice->getCategory()?->getName() ?? 'Autres charges', self::exclTax($invoice));
            }
            if ($invoice->getStampDuty() > 0) {
                $add('Timbres fiscaux', $invoice->getStampDuty());
            }
        }
        $salaries = $this->salaries($cafe, $p);
        $employerCost = null === $payrollCost ? null : $payrollCost($p->from->format('Y-m'));
        foreach ($this->expenses($cafe, $p) as $expense) {
            if (isset($salaries['linked'][$expense->getId()])) {
                continue; // versement de paie : compté au mois de paie, ci-dessous
            }
            if ($expense->getCategory()->isOperatingExpense()) {
                $add($expense->getCategory()->getName(), $expense->getChargeAmount());
            }
        }
        // Avec les bulletins : le coût réel pour le café (cotisations comprises), comme en comptabilité
        $salaryCost = $employerCost ?? $salaries['cost'];
        if ($salaryCost > 0) {
            $add('Salaires', $salaryCost);
        }
        uksort($overhead, (new \Collator('fr_FR'))->compare(...));
        $totalOverhead = array_sum($overhead);

        return [
            'period' => $p->label(),
            'revenueExclTax' => $revenue,
            'partnerDiscounts' => array_sum(array_column($sales, 'partnerDiscount')),
            'costOfGoodsSold' => $cogs,
            'grossMargin' => $gross,
            'grossMarginRate' => $revenue > 0 ? round($gross / $revenue * 100, 1) : null,
            'overhead' => array_map(static fn ($k, $v) => ['category' => $k, 'amount' => $v], array_keys($overhead), $overhead),
            'totalOverhead' => $totalOverhead,
            'result' => $gross - $totalOverhead,
            'salaries' => ['due' => $salaries['due'], 'paid' => $salaries['paid'], 'pending' => max(0, $salaries['due'] - $salaries['paid']), 'employerCost' => $employerCost],
        ];
    }

    /**
     * Salaires du mois : le salaire prévu de chaque salarié compte dans le résultat,
     * même s'il n'est pas encore versé. Avances et soldes du mois ne s'y ajoutent pas.
     *
     * @return array{due: int, paid: int, cost: int, linked: array<int, true>}
     */
    private function salaries(Cafe $cafe, Period $p): array
    {
        $month = $p->from->format('Y-m');
        $payrolls = [];
        foreach ($this->em->getRepository(Payroll::class)->findBy(['cafe' => $cafe, 'month' => $month]) as $payroll) {
            $payrolls[$payroll->getEmployee()->getId()] = $payroll->getSalary();
        }
        $due = 0;
        foreach ($this->em->getRepository(Employee::class)->findBy(['cafe' => $cafe]) as $employee) {
            // Sans paie saisie, le salaire convenu ne compte qu'à partir de l'embauche (ou de l'ajout de la fiche)
            $salary = $payrolls[$employee->getId()] ?? ($employee->isActive() && $employee->getPayExpectedFrom() <= $p->to ? $employee->getMonthlySalary() : null);
            if (null !== $salary && (null === $employee->getHiredOn() || $employee->getHiredOn() <= $p->to)) {
                $due += $salary;
            }
        }
        $paid = 0;
        foreach ($this->em->getRepository(SalaryPayment::class)->forMonth($cafe, $month) as $payment) {
            $paid += $payment->getAmount();
        }
        $linked = [];
        $ids = $this->em->createQueryBuilder()->select('IDENTITY(s.expense) AS id')->from(SalaryPayment::class, 's')
            ->where('s.cafe = :cafe')->setParameter('cafe', $cafe)->getQuery()->getSingleColumnResult();
        foreach ($ids as $id) {
            $linked[(int) $id] = true;
        }

        return ['due' => $due, 'paid' => $paid, 'cost' => max($due, $paid), 'linked' => $linked];
    }

    /**
     * Coût matière : part du chiffre d'affaires HT dépensée en ingrédients, au global et par article.
     * Par article, le coût est celui de sa recette au coût moyen actuel des produits.
     *
     * @return array<string, mixed>
     */
    public function materialCost(Cafe $cafe, Period $p): array
    {
        $statement = $this->incomeStatement($cafe, $p);
        $sold = [];
        foreach ($this->closures($cafe, $p) as $closure) {
            foreach ($closure->getLines() as $line) {
                if (null !== $line->getArticle()) {
                    $sold[$line->getArticle()->getId()] = ($sold[$line->getArticle()->getId()] ?? 0) + $line->getQuantity();
                }
            }
        }

        $articles = array_map(function (Article $a) use ($sold): array {
            $cost = $this->recipeCost($a);
            $priceExclTax = (int) round($a->getSalePrice() * 100 / (100 + $a->getVatRate()));

            return [
                'article' => $a->getName(),
                'salePrice' => $a->getSalePrice(),
                'salePriceExclTax' => $priceExclTax,
                'recipeCost' => $cost,
                'margin' => $priceExclTax - $cost,
                'costRate' => $priceExclTax > 0 ? round($cost / $priceExclTax * 100, 1) : null,
                'quantitySold' => $sold[$a->getId()] ?? 0,
            ];
        }, array_filter($this->articles->forCafe($cafe), static fn (Article $a) => $a->hasRecipe()));
        usort($articles, static fn ($x, $y) => $y['quantitySold'] <=> $x['quantitySold'] ?: strcmp($x['article'], $y['article']));

        return [
            'period' => $p->label(),
            'revenueExclTax' => $statement['revenueExclTax'],
            'materialCost' => $statement['costOfGoodsSold']['total'],
            'rate' => $statement['revenueExclTax'] > 0 ? round($statement['costOfGoodsSold']['total'] / $statement['revenueExclTax'] * 100, 1) : null,
            'articles' => array_values($articles),
        ];
    }

    /** Coût d'une vente selon la recette, au coût moyen (à défaut, dernier coût) des produits. */
    public function recipeCost(Article $article): int
    {
        $cost = 0.0;
        foreach ($article->getRecipe() as $line) {
            $product = $line->getProduct();
            $unit = $product->getAverageCost() > 0 ? $product->getAverageCost() : $product->getLastCost();
            $cost += $line->getQuantity() * $unit;
        }

        return (int) round($cost);
    }

    /** @return list<array{supplier: string, amount: int, count: int}> achats HT par fournisseur */
    public function purchasesBySupplier(Cafe $cafe, Period $p): array
    {
        $by = [];
        foreach ($this->invoices($cafe, $p) as $invoice) {
            $name = $invoice->getSupplier()?->getName() ?? 'Sans fournisseur';
            $by[$name] ??= ['supplier' => $name, 'amount' => 0, 'count' => 0];
            $by[$name]['amount'] += self::exclTax($invoice);
            ++$by[$name]['count'];
        }
        usort($by, static fn ($a, $b) => $b['amount'] <=> $a['amount']);

        return array_values($by);
    }

    /** Total HT : celui lu sur la facture, ou à défaut la somme des lignes. */
    private static function exclTax(Invoice $invoice): int
    {
        if (null !== $invoice->getTotalExclTax()) {
            return $invoice->getTotalExclTax();
        }
        $sum = 0;
        foreach ($invoice->getLines() as $line) {
            $sum += $line->getTotal();
        }

        return $sum;
    }
}
