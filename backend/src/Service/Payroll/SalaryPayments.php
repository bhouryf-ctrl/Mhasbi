<?php

namespace App\Service\Payroll;

use App\Entity\Employee;
use App\Entity\Expense;
use App\Entity\ExpenseCategory;
use App\Entity\Payroll;
use App\Entity\SalaryPayment;
use App\Enum\PaymentMethod;
use App\Exception\BusinessRuleException;
use App\Service\Money;
use Doctrine\ORM\EntityManagerInterface;

/** Versements de salaire (avance ou solde) : une sortie d'argent « Salaires » liée au mois du salarié. */
final class SalaryPayments
{
    public function __construct(private readonly EntityManagerInterface $em, private readonly StaffDays $staffDays, private readonly \App\Service\Hr\Tips $tips)
    {
    }

    /** Salaire du mois : celui confirmé dans la paie, sinon le salaire de la fiche (payé à la journée : les jours travaillés). */
    /** @var array<string, int> net du bulletin par salarié et mois, donné par la paie avant un versement */
    private array $bulletinNets = [];

    public function useBulletinNet(Employee $employee, string $month, ?int $net): void
    {
        if (null !== $net) {
            $this->bulletinNets[$employee->getId().'|'.$month] = $net;
        }
    }

    public function salaryFor(Employee $employee, string $month): ?int
    {
        $confirmed = $this->em->getRepository(Payroll::class)->findOneBy(['employee' => $employee, 'month' => $month])?->getSalary();
        $bulletin = $employee->isPaidByDay() ? null : ($this->bulletinNets[$employee->getId().'|'.$month] ?? null);
        if (null !== $confirmed || null !== $bulletin || !$employee->isPaidByDay()) {
            $salary = $confirmed ?? $bulletin ?? $employee->getMonthlySalary();
        } else {
            // Payé à la journée : ce qui est gagné à ce jour (jours travaillés au planning et congés payés)
            $days = $this->staffDays->month($employee, $month);
            $salary = (int) $employee->getDailyRate() * ($days['workedToDate'] + $days['leave']);
        }

        // Pourboires reversés sur la paie : déjà dans le net du bulletin ; ajoutés à part seulement sans bulletin
        return null === $salary ? null : $salary + (null === $confirmed && null === $bulletin ? $this->tips->forPayslip($employee, $month) : 0);
    }

    /** @return list<SalaryPayment> */
    public function payments(Employee $employee, string $month): array
    {
        return $this->em->getRepository(SalaryPayment::class)->findBy(['employee' => $employee, 'month' => $month], ['id' => 'ASC']);
    }

    /** Déjà versé avant le solde du mois : les avances et, par défaut, les paies de la semaine. */
    public function advances(Employee $employee, string $month, bool $withWeeks = true): int
    {
        return array_sum(array_map(static fn (SalaryPayment $p) => SalaryPayment::ADVANCE === $p->getKind() || ($withWeeks && SalaryPayment::WEEK === $p->getKind()) ? $p->getAmount() : 0, $this->payments($employee, $month)));
    }

    /** Ce qu'il reste à verser sur le mois (null : salaire inconnu). */
    public function remaining(Employee $employee, string $month): ?int
    {
        $salary = $this->salaryFor($employee, $month);

        return null === $salary ? null : $salary - array_sum(array_map(static fn (SalaryPayment $p) => $p->getAmount(), $this->payments($employee, $month)));
    }

    /** Sans montant, le solde paie tout le reste du mois. Le versement est enregistré (flush). */
    public function pay(Employee $employee, string $month, string $kind, ?int $amount, \DateTimeImmutable $date, PaymentMethod $method, string $monthLabel): SalaryPayment
    {
        $salary = $this->salaryFor($employee, $month);
        $remaining = $this->remaining($employee, $month);
        $amount ??= SalaryPayment::BALANCE === $kind ? $remaining : null;
        if (null === $amount || $amount <= 0) {
            throw new BusinessRuleException([SalaryPayment::BALANCE === $kind && null === $salary
                ? 'Renseignez d\'abord le salaire du mois.'
                : 'Indiquez un montant supérieur à zéro.']);
        }
        if (null !== $remaining && $amount > $remaining) {
            throw new BusinessRuleException([sprintf('Le versement dépasse le reste à payer de %s (%s).', $employee->getName(), Money::format(max(0, $remaining)))]);
        }
        $label = SalaryPayment::ADVANCE === $kind
            ? sprintf('Avance sur salaire – %s (%s)', $employee->getName(), $monthLabel)
            : sprintf('Salaire %s – %s', $monthLabel, $employee->getName());
        $expense = (new Expense($this->salariesCategory($employee), $label, $date, $amount))->markPaid($date, $method);
        $this->em->persist($payment = new SalaryPayment($employee, $month, $kind, $expense));
        $this->em->flush();

        return $payment;
    }

    /**
     * Avance étalée (prêt sur salaire) : l'argent est donné une fois, puis retiré en parts égales
     * sur les salaires de $months mois à partir de $firstMonth. Chaque part est une avance du mois concerné ;
     * la sortie d'argent est le jour du versement, la charge tombe dans le mois où elle est retirée.
     *
     * @return list<SalaryPayment>
     */
    public function paySpread(Employee $employee, string $firstMonth, int $amount, int $months, \DateTimeImmutable $date, PaymentMethod $method, callable $monthLabel): array
    {
        if ($months < 2 || $months > 6) {
            throw new BusinessRuleException(['Étalez une avance sur 2 à 6 mois.']);
        }
        if ($amount <= 0) {
            throw new BusinessRuleException(['Indiquez un montant supérieur à zéro.']);
        }
        $part = intdiv($amount, $months);
        $parts = array_fill(0, $months, $part);
        $parts[0] += $amount - $part * $months;
        $payments = [];
        $this->em->wrapInTransaction(function () use ($employee, $firstMonth, $parts, $months, $date, $method, $monthLabel, &$payments): void {
            foreach ($parts as $i => $value) {
                $month = (new \DateTimeImmutable($firstMonth.'-01'))->modify("+$i months")->format('Y-m');
                $remaining = $this->remaining($employee, $month);
                if (null !== $remaining && $value > $remaining) {
                    throw new BusinessRuleException([sprintf('La part de %s dépasse le reste à payer de %s (%s).', $monthLabel($month), $employee->getName(), Money::format(max(0, $remaining)))]);
                }
                $incurred = 0 === $i ? $date : new \DateTimeImmutable($month.'-01');
                $label = sprintf('Avance étalée %d/%d – %s (%s)', $i + 1, $months, $employee->getName(), $monthLabel($month));
                $expense = (new Expense($this->salariesCategory($employee), $label, $incurred, $value))->markPaid($date, $method);
                $this->em->persist($payments[] = new SalaryPayment($employee, $month, SalaryPayment::ADVANCE, $expense));
                $this->em->flush();
            }
        });

        return $payments;
    }

    /**
     * Semaines du mois (lundi à dimanche, coupées au début et à la fin du mois) : jours travaillés à ce jour,
     * gagné, déjà versé, et reste dû. Payé à la journée : prix de la journée × jours ; au mois : salaire × jours / 26.
     *
     * @return list<array{start: string, end: string, workedDays: int, earned: int, paid: int, due: int, finished: bool}>
     */
    public function weeks(Employee $employee, string $month): array
    {
        $first = new \DateTimeImmutable($month.'-01');
        $last = $first->modify('last day of this month');
        $today = new \DateTimeImmutable('today');
        $shifts = $this->em->createQuery('SELECT s FROM App\Entity\Shift s WHERE s.employee = :e AND s.date >= :a AND s.date <= :b')
            ->setParameters(['e' => $employee, 'a' => $first, 'b' => min($last, $today)])->getResult();
        $worked = [];
        foreach ($shifts as $shift) {
            if ('absent' !== $shift->getAttendance()) {
                $worked[$shift->getDate()->format('Y-m-d')] = true;
            }
        }
        $paidByWeek = [];
        $advances = $this->advances($employee, $month, false);
        foreach ($this->payments($employee, $month) as $p) {
            if (SalaryPayment::WEEK === $p->getKind() && null !== $p->getWeekStart()) {
                $key = $p->getWeekStart()->format('Y-m-d');
                $paidByWeek[$key] = ($paidByWeek[$key] ?? 0) + $p->getAmount();
            }
        }
        $weeks = [];
        for ($monday = $first->modify('monday this week'); $monday <= $last; $monday = $monday->modify('+7 days')) {
            $from = max($monday, $first);
            $to = min($monday->modify('+6 days'), $last);
            $days = \count(array_filter(array_keys($worked), static fn (string $d) => $d >= $from->format('Y-m-d') && $d <= $to->format('Y-m-d')));
            $earned = $employee->isPaidByDay()
                ? (int) $employee->getDailyRate() * $days
                : (int) round((int) $employee->getMonthlySalary() * $days / TunisianPayroll::WORKING_DAYS);
            $paid = $paidByWeek[$monday->format('Y-m-d')] ?? 0;
            // Les avances du mois sont retenues sur les premières semaines pas encore payées
            $deducted = min($advances, max(0, $earned - $paid));
            $advances -= $deducted;
            $weeks[] = ['start' => $monday->format('Y-m-d'), 'from' => $from->format('Y-m-d'), 'end' => $to->format('Y-m-d'), 'workedDays' => $days,
                'earned' => $earned, 'paid' => $paid, 'advanceDeducted' => $deducted, 'due' => max(0, $earned - $paid - $deducted), 'finished' => $to < $today];
        }

        return $weeks;
    }

    /** Verse ce qui est dû pour une semaine (au plus le reste à payer du mois). */
    public function payWeek(Employee $employee, string $month, \DateTimeImmutable $monday, \DateTimeImmutable $date, PaymentMethod $method): SalaryPayment
    {
        $week = array_values(array_filter($this->weeks($employee, $month), static fn (array $w) => $w['start'] === $monday->format('Y-m-d')))[0]
            ?? throw new BusinessRuleException(['Cette semaine n\'est pas dans le mois choisi.']);
        $remaining = $this->remaining($employee, $month);
        $amount = null === $remaining ? $week['due'] : min($week['due'], $remaining);
        if ($amount <= 0) {
            throw new BusinessRuleException([0 === $week['workedDays']
                ? 'Aucun jour travaillé au planning cette semaine (jusqu\'à aujourd\'hui).'
                : 'Cette semaine est déjà payée.']);
        }
        $label = sprintf('Salaire semaine du %s – %s', (new \DateTimeImmutable($week['from']))->format('d/m'), $employee->getName());
        $expense = (new Expense($this->salariesCategory($employee), $label, $date, $amount))->markPaid($date, $method);
        $this->em->persist($payment = new SalaryPayment($employee, $month, SalaryPayment::WEEK, $expense, $monday));
        $this->em->flush();

        return $payment;
    }

    private function salariesCategory(Employee $employee): ExpenseCategory
    {
        $repository = $this->em->getRepository(ExpenseCategory::class);
        $category = $repository->findOneBy(['cafe' => $employee->getCafe(), 'systemKey' => ExpenseCategory::SALARIES]);
        if (null === $category) {
            $category = (new ExpenseCategory($employee->getCafe(), 'Salaires', '640', true))->setSystemKey(ExpenseCategory::SALARIES);
            $this->em->persist($category);
        }

        return $category;
    }
}
