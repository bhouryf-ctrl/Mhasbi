<?php

namespace App\Service\Treasury;

use App\Entity\Cafe;
use App\Entity\Employee;
use App\Entity\RecurringExpense;
use App\Service\Analytics\SalesForecast;
use App\Service\Payroll\SalaryPayments;
use App\Service\Payroll\TunisianPayroll;
use Doctrine\DBAL\Connection;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Argent disponible (caisse et banque) prévu jour par jour : ventes attendues, moins ce qui est déjà à payer, les
 * charges de chaque mois, les salaires, la CNSS, et les achats et petites dépenses au rythme des derniers mois.
 */
final class CashForecast
{
    /** Jours passés qui donnent le rythme des achats, des petites dépenses et de la part payée par carte */
    private const LOOKBACK = 60;

    public function __construct(
        private readonly EntityManagerInterface $em,
        private readonly Connection $db,
        private readonly TreasuryService $treasury,
        private readonly SalesForecast $sales,
        private readonly SalaryPayments $salaries,
    ) {
    }

    /** @return array<string, mixed> */
    public function forecast(Cafe $cafe, \DateTimeImmutable $today, int $days = 60): array
    {
        $today = $today->setTime(0, 0);
        $end = $today->modify("+$days days");
        $pace = $this->pace($cafe, $today);
        /** @var list<array{date: string, kind: string, label: string, amount: int}> $events */
        $events = [];
        $add = static function (\DateTimeImmutable $date, string $kind, string $label, int $amount) use (&$events, $today, $end): void {
            // En retard : à payer dès maintenant
            $date = max($date, $today);
            if ($date <= $end && 0 !== $amount) {
                $events[] = ['date' => $date->format('Y-m-d'), 'kind' => $kind, 'label' => $label, 'amount' => $amount];
            }
        };

        // Ventes : à partir de demain, celles d'aujourd'hui sont peut-être déjà comptées
        // Jour sans passé comparable (premier Ramadan dans Mhasbi) : compté comme un jour moyen, et signalé
        $feeRate = ($cafe->getCardFeeRate() ?? 0) / 10_000;
        $expected = array_map(static fn (array $f): ?int => $f['revenue'], $this->sales->revenue($cafe, $today->modify('+1 day'), $end, $today));
        $known = array_filter($expected, static fn ($v) => null !== $v);
        $average = [] === $known ? 0 : (int) round(array_sum($known) / \count($known));
        foreach ($expected as $date => $revenue) {
            $revenue ??= $average;
            $day = new \DateTimeImmutable($date);
            $add($day, 'sales', 'Ventes prévues', $revenue);
            $add($day, 'fees', 'Commission sur les cartes', -(int) round($revenue * $pace['cardShare'] * $feeRate));
            $add($day, 'purchases', 'Achats de marchandises', -(int) round($revenue * $pace['purchaseShare']));
        }
        foreach ($this->treasury->schedule($cafe, $today, $days) as $s) {
            $add(new \DateTimeImmutable($s['dueDate']), 'due', $s['label'], -$s['amount']);
        }
        $staff = $this->staff($cafe, $today, $end, $add);
        $this->recurring($cafe, $today, $end, $staff, $add);
        for ($d = $today->modify('+1 day'); $d <= $end; $d = $d->modify('+1 day')) {
            $add($d, 'other', 'Autres dépenses', -$pace['otherPerDay']);
        }

        $byDay = [];
        foreach ($events as $e) {
            $byDay[$e['date']][] = $e;
        }
        $balance = $start = $this->treasury->balances($cafe, $today)['total'];
        $curve = [];
        $lowest = null;
        $negative = null;
        for ($d = $today; $d <= $end; $d = $d->modify('+1 day')) {
            $date = $d->format('Y-m-d');
            $balance += array_sum(array_column($byDay[$date] ?? [], 'amount'));
            $curve[] = ['date' => $date, 'balance' => $balance];
            if (null === $lowest || $balance < $lowest['balance']) {
                $lowest = ['date' => $date, 'balance' => $balance];
            }
            $negative ??= $balance < 0 ? $date : null;
        }
        $middle = min(30, $days);
        $fixed = array_values(array_filter($events, static fn ($e) => \in_array($e['kind'], ['due', 'recurring', 'salaries', 'social'], true)));
        usort($fixed, static fn ($a, $b) => strcmp($a['date'], $b['date']));

        return [
            'start' => $start,
            'curve' => $curve,
            'at30' => $curve[$middle]['balance'],
            'at60' => $curve[$days]['balance'],
            'lowest' => $lowest,
            'negativeOn' => $negative,
            'totals30' => self::totals($events, $today->modify("+$middle days")),
            'totals60' => self::totals($events, $end),
            'events' => $fixed,
            'unknownDays' => \count($expected) - \count($known),
            'cardShare' => round($pace['cardShare'] * 100, 1),
            'purchaseShare' => round($pace['purchaseShare'] * 100, 1),
            'cardFeeRate' => $cafe->getCardFeeRate(),
        ];
    }

    /** @return array<string, int> */
    private static function totals(array $events, \DateTimeImmutable $to): array
    {
        $out = [];
        foreach ($events as $e) {
            if ($e['date'] <= $to->format('Y-m-d')) {
                $out[$e['kind']] = ($out[$e['kind']] ?? 0) + $e['amount'];
            }
        }

        return $out;
    }

    /**
     * Rythme des derniers jours : part des ventes payée par carte, part des ventes dépensée en marchandises, et
     * dépenses qui ne sont ni mensuelles, ni des salaires.
     *
     * @return array{cardShare: float, purchaseShare: float, otherPerDay: int}
     */
    private function pace(Cafe $cafe, \DateTimeImmutable $today): array
    {
        $p = ['cafe' => $cafe->getId(), 'from' => $today->modify('-'.self::LOOKBACK.' days')->format('Y-m-d'), 'to' => $today->format('Y-m-d')];
        $sales = $this->db->fetchAssociative("SELECT COALESCE(SUM(total_collected), 0) AS total, COALESCE(SUM(card_amount), 0) AS card, MIN(business_date) AS first
            FROM cash_closure WHERE cafe_id = :cafe AND status = 'validated' AND business_date >= :from AND business_date < :to", $p);
        $bought = (int) $this->db->fetchOne("SELECT COALESCE(SUM(total_incl_tax), 0) FROM invoice WHERE cafe_id = :cafe AND status = 'validated' AND kind <> 'overhead' AND issued_on >= :from AND issued_on < :to", $p);
        $other = (int) $this->db->fetchOne('SELECT COALESCE(SUM(e.amount_excl_tax + e.vat), 0) FROM expense e WHERE e.cafe_id = :cafe AND e.recurring_id IS NULL AND e.incurred_on >= :from AND e.incurred_on < :to
            AND NOT EXISTS (SELECT 1 FROM salary_payment s WHERE s.expense_id = e.id)
            AND NOT EXISTS (SELECT 1 FROM expense_category c WHERE c.id = e.category_id AND (c.system_key IS NOT NULL OR c.account_code LIKE \'64%\' OR c.account_code LIKE \'66%\' OR c.account_code LIKE \'627%\'))', $p);
        $total = (int) $sales['total'];
        // Établissement récent : le rythme se calcule sur les jours vraiment travaillés
        $days = null === $sales['first'] ? self::LOOKBACK : max(7, (int) (new \DateTimeImmutable($sales['first']))->diff($today)->days);

        return ['cardShare' => $total > 0 ? min(1, $sales['card'] / $total) : 0.0, 'purchaseShare' => $total > 0 ? min(1, $bought / $total) : 0.0, 'otherPerDay' => (int) round($other / min($days, self::LOOKBACK))];
    }

    /**
     * Salaires nets à la fin de chaque mois (moins ce qui est déjà versé), et CNSS du trimestre le 15 qui suit.
     *
     * @return bool vrai si des salaires sont connus
     */
    private function staff(Cafe $cafe, \DateTimeImmutable $today, \DateTimeImmutable $end, callable $add): bool
    {
        $known = false;
        /** @var array<string, int> $social cotisations CNSS par mois */
        $social = [];
        /** @var list<Employee> $employees */
        $employees = $this->em->getRepository(Employee::class)->findBy(['cafe' => $cafe, 'active' => true]);
        foreach ($employees as $e) {
            $salary = $e->isPaidByDay() ? (int) $e->getDailyRate() * TunisianPayroll::WORKING_DAYS : (int) $e->getMonthlySalary();
            if ($salary <= 0) {
                continue;
            }
            $known = true;
            $args = [$salary, 0, $e->isHeadOfFamily(), $e->getChildren(), null, 0, match ($e->getContractType()) {
                'sivp' => TunisianPayroll::REGIME_SIVP, 'karama' => TunisianPayroll::REGIME_KARAMA, default => TunisianPayroll::REGIME_GENERAL,
            }];
            // Taux du mois de chaque salaire : une réforme (ou un taux saisi) change la prévision à partir de son mois
            $slipOf = static function (string $month) use ($e, $args, $cafe): array {
                TunisianPayroll::forMonth($month, $cafe->getPayrollRates());

                return 'gross' === $e->getSalaryBasis() ? TunisianPayroll::fromGross(...$args) : TunisianPayroll::fromNet(...$args);
            };
            for ($m = $today->modify('first day of -3 months'); $m <= $end; $m = $m->modify('+1 month')) {
                $slip = $slipOf($m->format('Y-m'));
                $social[$m->format('Y-m')] = ($social[$m->format('Y-m')] ?? 0) + (int) ($slip['cnss'] ?? 0) + (int) ($slip['cnssEmployer'] ?? 0) + (int) ($slip['workAccident'] ?? 0);
            }
            // Le mois passé seulement s'il a commencé d'être payé dans Mhasbi : sinon il l'a sans doute été hors de Mhasbi
            for ($m = $today->modify('first day of last month'); $m <= $end; $m = $m->modify('+1 month')) {
                $month = $m->format('Y-m');
                $paid = array_sum(array_map(static fn ($p) => $p->getAmount(), $this->salaries->payments($e, $month)));
                $last = $m->modify('last day of this month');
                if (($last < $today && 0 === $paid) || (null !== $e->getHiredOn() && $e->getHiredOn() > $last)) {
                    continue;
                }
                $net = (int) $slipOf($month)['net'] + $e->getTransportAllowance() + $e->getAttendanceBonus();
                $add($last, 'salaries', 'Salaires de '.self::month($m), -max(0, $net - $paid));
            }
        }
        for ($m = $today->modify('first day of this month'); $m <= $end; $m = $m->modify('+1 month')) {
            $due = $m->modify('+14 days');
            if (\in_array((int) $m->format('n'), [1, 4, 7, 10], true) && $due >= $today) {
                $quarter = array_map(static fn (int $k) => $social[$m->modify("-$k months")->format('Y-m')] ?? 0, [1, 2, 3]);
                $add($due, 'social', 'CNSS du trimestre (estimation)', -array_sum($quarter));
            }
        }

        return $known;
    }

    /** Charges de chaque mois pas encore créées (loyer, abonnements) ; les salaires déjà comptés par la paie sont passés. */
    private function recurring(Cafe $cafe, \DateTimeImmutable $today, \DateTimeImmutable $end, bool $staff, callable $add): void
    {
        /** @var list<RecurringExpense> $models */
        $models = $this->em->getRepository(RecurringExpense::class)->findBy(['cafe' => $cafe, 'active' => true]);
        foreach ($models as $r) {
            if ($staff && str_starts_with($r->getCategory()->getAccountCode(), '64')) {
                continue;
            }
            for ($m = $today->modify('first day of this month'); $m <= $end; $m = $m->modify('+1 month')) {
                $date = $m->setDate((int) $m->format('Y'), (int) $m->format('n'), $r->getDayOfMonth());
                // Jusqu'à aujourd'hui, la charge est déjà créée : payée, ou dans l'échéancier
                if ($date > $today && $date >= $r->getStartsOn()) {
                    $add($date, 'recurring', $r->getLabel(), -($r->getAmountExclTax() + $r->getVat()));
                }
            }
        }
    }

    private static function month(\DateTimeImmutable $m): string
    {
        return ['', 'janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre'][(int) $m->format('n')];
    }
}
