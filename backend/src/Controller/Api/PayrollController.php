<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\Employee;
use App\Entity\Expense;
use App\Entity\ExpenseCategory;
use App\Entity\Payroll;
use App\Entity\SalaryPayment;
use App\Entity\Shift;
use App\Enum\PaymentMethod;
use App\Exception\BusinessRuleException;
use App\Service\Money;
use App\Service\Payroll\StaffDays;
use App\Service\Payroll\TunisianPayroll;
use Symfony\Component\HttpFoundation\Response;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\Routing\Attribute\Route;

/**
 * Paie du mois : salaire de chaque salarié (à confirmer chaque mois), avances, solde et reste à payer.
 * Les avances et les soldes sont enregistrés comme charges payées dans la catégorie Salaires.
 */
#[Route('/api')]
final class PayrollController extends ApiController
{
    private const MONTHS = ['', 'janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre'];

    #[Route('/payroll', methods: ['GET'])]
    public function month(Request $request): JsonResponse
    {
        $month = self::monthOf(Payload::fromArray($request->query->all())->string('month'));
        $payrolls = $this->payrolls($month);
        $payments = $this->payments($month);
        $minutes = $this->plannedMinutes($month);

        $rows = [];
        foreach ($this->em->getRepository(Employee::class)->findBy(['cafe' => $this->cafe()], ['name' => 'ASC']) as $employee) {
            $id = $employee->getId();
            $mine = array_values(array_filter($payments, static fn (SalaryPayment $p) => $p->getEmployee() === $employee));
            // Les anciens salariés n'apparaissent que s'il reste quelque chose ce mois-là
            if (!$employee->isActive() && [] === $mine && !isset($payrolls[$id])) {
                continue;
            }
            $rows[] = $this->row($employee, $month, $payrolls[$id] ?? null, $mine, $minutes[$id] ?? 0);
        }

        return $this->json([
            'month' => $month,
            'employees' => $rows,
            'totalSalary' => array_sum(array_map(static fn ($r) => $r['salary'] ?? 0, $rows)),
            'totalPaid' => array_sum(array_column($rows, 'paid')),
            'totalRemaining' => array_sum(array_map(static fn ($r) => max(0, $r['remaining'] ?? 0), $rows)),
            'toConfirm' => \count(array_filter($rows, static fn ($r) => !$r['confirmed'] && null !== $r['salary'])),
        ]);
    }

    /** Salaire du mois : { month, salary, note? } */
    #[Route('/payroll/{employeeId}', methods: ['PUT'], requirements: ['employeeId' => '\d+'])]
    public function setSalary(int $employeeId, Request $request): JsonResponse
    {
        $employee = $this->own(Employee::class, $employeeId);
        $in = Payload::fromRequest($request);
        $month = self::monthOf($in->string('month'));
        $salary = $in->positiveInt('salary') ?? throw new BusinessRuleException(['Indiquez le salaire du mois.']);
        if ($salary < 0) {
            throw new BusinessRuleException(['Le salaire ne peut pas être négatif.']);
        }
        $paid = array_sum(array_map(static fn (SalaryPayment $p) => $p->getAmount(), $this->payments($month, $employee)));
        if ($salary < $paid) {
            throw new BusinessRuleException([sprintf('%s a déjà reçu %s ce mois-ci : le salaire ne peut pas être inférieur.', $employee->getName(), Money::format($paid))]);
        }
        $payroll = $this->payrolls($month)[$employee->getId()] ?? null;
        if (null === $payroll) {
            $this->em->persist($payroll = new Payroll($employee, $month, $salary));
        }
        $payroll->update($salary, $in->string('note', null, 200) ?: null);
        $this->em->flush();

        return $this->json($this->row($employee, $month, $payroll, $this->payments($month, $employee), $this->plannedMinutes($month)[$employee->getId()] ?? 0));
    }

    /**
     * Avance ou solde : { employeeId, kind: advance | balance, amount?, date?, month?, paymentMethod }.
     * Sans montant, le solde paie tout le reste du mois.
     */
    #[Route('/salary-payments', methods: ['POST'])]
    public function pay(Request $request): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $employee = $this->own(Employee::class, $in->int('employeeId'));
        $kind = $in->string('kind', SalaryPayment::ADVANCE);
        if (!\in_array($kind, [SalaryPayment::ADVANCE, SalaryPayment::BALANCE], true)) {
            throw new BusinessRuleException(['Type de versement attendu : avance (advance) ou solde (balance).']);
        }
        $date = $in->date('date') ?? new \DateTimeImmutable('today');
        $month = self::monthOf($in->string('month') ?? $date->format('Y-m'));
        $method = PaymentMethod::tryFrom((string) $in->string('paymentMethod', 'cash'))
            ?? throw new BusinessRuleException(['Mode de paiement inconnu.']);

        $salary = $this->salaryFor($employee, $month);
        $paid = array_sum(array_map(static fn (SalaryPayment $p) => $p->getAmount(), $this->payments($month, $employee)));
        $remaining = null === $salary ? null : $salary - $paid;
        $amount = $in->positiveInt('amount') ?? (SalaryPayment::BALANCE === $kind ? $remaining : null);
        if (null === $amount || $amount <= 0) {
            throw new BusinessRuleException([SalaryPayment::BALANCE === $kind && null === $salary
                ? 'Renseignez d\'abord le salaire du mois.'
                : 'Indiquez un montant supérieur à zéro.']);
        }
        if (null !== $remaining && $amount > $remaining) {
            throw new BusinessRuleException([sprintf('Le versement dépasse le reste à payer de %s (%s).', $employee->getName(), Money::format(max(0, $remaining)))]);
        }

        $label = SalaryPayment::ADVANCE === $kind
            ? sprintf('Avance sur salaire – %s (%s)', $employee->getName(), self::label($month))
            : sprintf('Salaire %s – %s', self::label($month), $employee->getName());
        $expense = (new Expense($this->salariesCategory(), $label, $date, $amount))->markPaid($date, $method);
        $this->em->persist($payment = new SalaryPayment($employee, $month, $kind, $expense));
        $this->em->flush();

        return $this->json(self::payment($payment), 201);
    }

    /** Annuler un versement saisi par erreur : la charge correspondante disparaît aussi. */
    #[Route('/salary-payments/{id}', methods: ['DELETE'], requirements: ['id' => '\d+'])]
    public function cancel(int $id): JsonResponse
    {
        $this->em->remove($this->own(SalaryPayment::class, $id));
        $this->em->flush();

        return $this->json(null, 204);
    }

    /** Historique d'un salarié sur 12 mois. */
    #[Route('/employees/{id}/payroll', methods: ['GET'], requirements: ['id' => '\d+'])]
    public function history(int $id, Request $request): JsonResponse
    {
        $employee = $this->own(Employee::class, $id);
        $last = self::monthOf(Payload::fromArray($request->query->all())->string('month'));
        $months = [];
        for ($k = 0; $k < 12; ++$k) {
            $month = (new \DateTimeImmutable($last.'-01'))->modify("-$k months")->format('Y-m');
            $row = $this->row($employee, $month, $this->payrolls($month)[$employee->getId()] ?? null, $this->payments($month, $employee), 0);
            if ($row['confirmed'] || [] !== $row['payments']) {
                $months[] = ['month' => $month, 'label' => self::label($month)] + array_intersect_key($row, array_flip(['salary', 'confirmed', 'advances', 'paid', 'remaining', 'note']));
            }
        }

        return $this->json(['employee' => $employee->getName(), 'monthlySalary' => $employee->getMonthlySalary(), 'months' => $months]);
    }

    /**
     * Bulletin de paie du mois selon les règles tunisiennes (CNSS, IRPP, CSS), avec les journées non payées
     * (arrêt maladie, congé sans solde, absence non justifiée) tirées des demandes acceptées et du planning.
     * ?format=html : la page à imprimer.
     */
    #[Route('/payroll/{employeeId}/payslip', methods: ['GET'], requirements: ['employeeId' => '\d+'])]
    public function payslip(int $employeeId, Request $request, StaffDays $staffDays): Response
    {
        $employee = $this->own(Employee::class, $employeeId);
        $query = Payload::fromArray($request->query->all());
        $month = self::monthOf($query->string('month'));
        $contract = $employee->getMonthlySalary() ?? throw new BusinessRuleException([sprintf('Renseignez d\'abord le salaire mensuel de %s dans sa fiche (Équipe).', $employee->getName())]);
        [$slip, $days] = $this->computeSlip($employee, $month, $staffDays);
        $payroll = $this->payrolls($month)[$employee->getId()] ?? null;
        $paid = array_sum(array_map(static fn (SalaryPayment $p) => $p->getAmount(), $this->payments($month, $employee)));

        $notes = [];
        if ($days['sick'] > 0) {
            $notes[] = 'Arrêt maladie : ces journées ne sont pas payées par l\'employeur ; le salarié peut demander les indemnités journalières à la CNSS avec son certificat.';
        }
        if ($days['absences'] > 0) {
            $notes[] = sprintf('Absences notées au planning sans demande acceptée : %s.', implode(', ', array_map(static fn (string $d) => (new \DateTimeImmutable($d))->format('d/m'), $days['absenceDates'])));
        }
        $notes[] = 'Calcul indicatif selon le barème 2025 (CNSS 9,18 %, IRPP, CSS 0,5 %) : à faire valider par votre comptable.';

        $data = [
            'month' => $month,
            'monthLabel' => self::label($month),
            'cafe' => ['name' => $this->cafe()->getName(), 'taxId' => $this->cafe()->getTaxId()],
            'employee' => [
                'id' => $employee->getId(), 'name' => $employee->getName(), 'role' => $employee->getRole(),
                'hiredOn' => $employee->getHiredOn()?->format('Y-m-d'), 'cnssNumber' => $employee->getCnssNumber(),
                'headOfFamily' => $employee->isHeadOfFamily(), 'children' => $employee->getChildren(),
                'salaryBasis' => $employee->getSalaryBasis(), 'contractSalary' => $contract,
            ],
            'hours' => intdiv($this->plannedMinutes($month)[$employee->getId()] ?? 0, 60),
            'days' => [
                'working' => TunisianPayroll::WORKING_DAYS,
                'leave' => $days['leave'], 'unpaid' => $days['unpaid'], 'sick' => $days['sick'], 'absences' => $days['absences'],
                'paid' => TunisianPayroll::WORKING_DAYS - $slip['unpaidDays'],
            ],
            'requests' => array_map(static fn ($r) => [
                'id' => $r->getId(), 'kind' => $r->getKind(), 'start' => $r->getStartDate()->format('Y-m-d'), 'end' => $r->getEndDate()->format('Y-m-d'),
            ], $days['requests']),
            'slip' => $slip,
            'lines' => TunisianPayroll::lines($slip),
            'brackets' => TunisianPayroll::brackets((int) $slip['annualBase']),
            'reverse' => 'gross' === $employee->getSalaryBasis() ? null : TunisianPayroll::reverse($contract, $employee->isHeadOfFamily(), $employee->getChildren()),
            'leaveBalance' => $staffDays->leaveBalance($employee, (new \DateTimeImmutable($month.'-01'))->modify('last day of this month')),
            'confirmedSalary' => $payroll?->getSalary(),
            'paid' => $paid,
            'notes' => $notes,
        ];

        if ('html' === $query->string('format')) {
            return $this->render('payroll/payslip.html.twig', ['p' => $data]);
        }

        return $this->json($data);
    }

    /**
     * Calcul de la paie du mois pour toute l'équipe : { month }.
     * Pour chaque salarié actif dont le salaire convenu est connu, le bulletin est calculé
     * (jours non payés, CNSS, IRPP, CSS) et son net devient le salaire du mois.
     */
    #[Route('/payroll/compute', methods: ['POST'])]
    public function compute(Request $request, StaffDays $staffDays): JsonResponse
    {
        $month = self::monthOf(Payload::fromRequest($request)->string('month'));
        $payrolls = $this->payrolls($month);
        $computed = [];
        $missing = [];
        foreach ($this->em->getRepository(Employee::class)->findBy(['cafe' => $this->cafe(), 'active' => true], ['name' => 'ASC']) as $employee) {
            if (null === $employee->getMonthlySalary()) {
                $missing[] = ['employeeId' => $employee->getId(), 'name' => $employee->getName()];
                continue;
            }
            [$slip] = $this->computeSlip($employee, $month, $staffDays);
            $net = (int) $slip['net'];
            $paid = array_sum(array_map(static fn (SalaryPayment $p) => $p->getAmount(), $this->payments($month, $employee)));
            $saved = $net >= $paid;
            if ($saved) {
                $payroll = $payrolls[$employee->getId()] ?? null;
                if (null === $payroll) {
                    $this->em->persist($payroll = new Payroll($employee, $month, $net));
                }
                $payroll->update($net, 'Net du bulletin de paie');
            }
            $computed[] = [
                'employeeId' => $employee->getId(), 'name' => $employee->getName(),
                'gross' => (int) $slip['gross'], 'net' => $net, 'unpaidDays' => (int) $slip['unpaidDays'],
                'employerCost' => (int) $slip['employerCost'], 'paid' => $paid, 'saved' => $saved,
            ];
        }
        $this->em->flush();

        return $this->json([
            'month' => $month,
            'monthLabel' => self::label($month),
            'employees' => $computed,
            'missing' => $missing,
            'totalNet' => array_sum(array_column($computed, 'net')),
            'totalEmployerCost' => array_sum(array_column($computed, 'employerCost')),
        ]);
    }

    // ---

    /**
     * Bulletin d'un salarié pour un mois (le salaire convenu doit être connu).
     *
     * @return array{0: array<string, int|float>, 1: array<string, mixed>}
     */
    private function computeSlip(Employee $employee, string $month, StaffDays $staffDays): array
    {
        $contract = (int) $employee->getMonthlySalary();
        $days = $staffDays->month($employee, $month);
        $unpaid = $days['unpaid'] + $days['sick'] + $days['absences'];
        $slip = 'gross' === $employee->getSalaryBasis()
            ? TunisianPayroll::fromGross($contract, $unpaid, $employee->isHeadOfFamily(), $employee->getChildren())
            : TunisianPayroll::fromNet($contract, $unpaid, $employee->isHeadOfFamily(), $employee->getChildren());

        return [$slip, $days];
    }

    /** @param list<SalaryPayment> $payments */
    private function row(Employee $employee, string $month, ?Payroll $payroll, array $payments, int $minutes): array
    {
        $salary = $payroll?->getSalary() ?? $employee->getMonthlySalary();
        $advances = array_sum(array_map(static fn (SalaryPayment $p) => SalaryPayment::ADVANCE === $p->getKind() ? $p->getAmount() : 0, $payments));
        $paid = array_sum(array_map(static fn (SalaryPayment $p) => $p->getAmount(), $payments));

        return [
            'employeeId' => $employee->getId(),
            'name' => $employee->getName(),
            'role' => $employee->getRole(),
            'active' => $employee->isActive(),
            'monthlySalary' => $employee->getMonthlySalary(),
            'salary' => $salary,
            'confirmed' => null !== $payroll,
            'note' => $payroll?->getNote(),
            'advances' => $advances,
            'paid' => $paid,
            'remaining' => null === $salary ? null : $salary - $paid,
            'plannedMinutes' => $minutes,
            'absences' => $absences = $this->attendance[$employee->getId()]['absences'] ?? 0,
            'lates' => $this->attendance[$employee->getId()]['lates'] ?? 0,
            // Retenue proposée pour les absences : un jour = salaire du mois / 26 jours ouvrables
            'absenceDeduction' => null === $employee->getMonthlySalary() || 0 === $absences ? 0 : (int) round($employee->getMonthlySalary() * $absences / 26),
            'payments' => array_map(self::payment(...), $payments),
        ];
    }

    private static function payment(SalaryPayment $p): array
    {
        return [
            'id' => $p->getId(),
            'employeeId' => $p->getEmployee()->getId(),
            'month' => $p->getMonth(),
            'kind' => $p->getKind(),
            'kindLabel' => SalaryPayment::ADVANCE === $p->getKind() ? 'Avance' : 'Solde',
            'amount' => $p->getAmount(),
            'date' => $p->getPaidOn()->format('Y-m-d'),
            'paymentMethod' => $p->getExpense()->getPaymentMethod()?->value,
            'paymentMethodLabel' => $p->getExpense()->getPaymentMethod()?->label(),
        ];
    }

    private function salaryFor(Employee $employee, string $month): ?int
    {
        return ($this->payrolls($month)[$employee->getId()] ?? null)?->getSalary() ?? $employee->getMonthlySalary();
    }

    /** @return array<int, Payroll> par identifiant de salarié */
    private function payrolls(string $month): array
    {
        $byEmployee = [];
        foreach ($this->em->getRepository(Payroll::class)->findBy(['cafe' => $this->cafe(), 'month' => $month]) as $payroll) {
            $byEmployee[$payroll->getEmployee()->getId()] = $payroll;
        }

        return $byEmployee;
    }

    /** @return list<SalaryPayment> */
    private function payments(string $month, ?Employee $employee = null): array
    {
        $criteria = ['cafe' => $this->cafe(), 'month' => $month] + (null === $employee ? [] : ['employee' => $employee]);
        $payments = $this->em->getRepository(SalaryPayment::class)->findBy($criteria, ['id' => 'ASC']);
        usort($payments, static fn (SalaryPayment $a, SalaryPayment $b) => $a->getPaidOn() <=> $b->getPaidOn());

        return $payments;
    }

    /** @return array<int, int> minutes prévues au planning, par salarié */
    /** @var array<int, array{absences?: int, lates?: int, presents?: int}> rempli par plannedMinutes() */
    private array $attendance = [];

    private function plannedMinutes(string $month): array
    {
        $this->attendance = [];
        $start = new \DateTimeImmutable($month.'-01');
        $minutes = [];
        $shifts = $this->em->createQueryBuilder()->select('s')->from(Shift::class, 's')
            ->where('s.cafe = :cafe AND s.date >= :a AND s.date < :b')
            ->setParameter('cafe', $this->cafe())->setParameter('a', $start)->setParameter('b', $start->modify('+1 month'))
            ->getQuery()->getResult();
        foreach ($shifts as $shift) {
            $id = $shift->getEmployee()->getId();
            $minutes[$id] = ($minutes[$id] ?? 0) + $shift->durationMinutes();
            // Feuille de présence : absences et retards du mois
            if (null !== $shift->getAttendance()) {
                $key = 'absent' === $shift->getAttendance() ? 'absences' : ('late' === $shift->getAttendance() ? 'lates' : 'presents');
                $this->attendance[$id][$key] = ($this->attendance[$id][$key] ?? 0) + 1;
            }
        }

        return $minutes;
    }

    private function salariesCategory(): ExpenseCategory
    {
        $repository = $this->em->getRepository(ExpenseCategory::class);
        $category = $repository->findOneBy(['cafe' => $this->cafe(), 'systemKey' => ExpenseCategory::SALARIES]);
        if (null === $category) {
            $category = (new ExpenseCategory($this->cafe(), 'Salaires', '640', true))->setSystemKey(ExpenseCategory::SALARIES);
            $this->em->persist($category);
        }

        return $category;
    }

    private static function monthOf(?string $month): string
    {
        if (null === $month || '' === $month) {
            return (new \DateTimeImmutable('today'))->format('Y-m');
        }
        if (!preg_match('/^\d{4}-(0[1-9]|1[0-2])$/', $month)) {
            throw new BusinessRuleException(['Mois attendu au format AAAA-MM.']);
        }

        return $month;
    }

    private static function label(string $month): string
    {
        return self::MONTHS[(int) substr($month, 5, 2)].' '.substr($month, 0, 4);
    }
}
