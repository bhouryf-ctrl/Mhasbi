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
    public function __construct(private readonly EntityManagerInterface $em, private readonly StaffDays $staffDays)
    {
    }

    /** Salaire du mois : celui confirmé dans la paie, sinon le salaire de la fiche (payé à la journée : les jours travaillés). */
    public function salaryFor(Employee $employee, string $month): ?int
    {
        $confirmed = $this->em->getRepository(Payroll::class)->findOneBy(['employee' => $employee, 'month' => $month])?->getSalary();
        if (null !== $confirmed || !$employee->isPaidByDay()) {
            return $confirmed ?? $employee->getMonthlySalary();
        }
        // Payé à la journée : ce qui est gagné à ce jour (jours travaillés au planning et congés payés)
        $days = $this->staffDays->month($employee, $month);

        return (int) $employee->getDailyRate() * ($days['workedToDate'] + $days['leave']);
    }

    /** @return list<SalaryPayment> */
    public function payments(Employee $employee, string $month): array
    {
        return $this->em->getRepository(SalaryPayment::class)->findBy(['employee' => $employee, 'month' => $month], ['id' => 'ASC']);
    }

    public function advances(Employee $employee, string $month): int
    {
        return array_sum(array_map(static fn (SalaryPayment $p) => SalaryPayment::ADVANCE === $p->getKind() ? $p->getAmount() : 0, $this->payments($employee, $month)));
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
