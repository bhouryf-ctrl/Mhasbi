<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\ClosedPayslip;
use App\Entity\Employee;
use App\Entity\EmploymentContract;
use App\Entity\Payroll;
use App\Entity\PayrollExtra;
use App\Entity\PayrollRun;
use App\Entity\SalaryChange;
use App\Entity\User;
use App\Enum\AccountRole;
use App\Entity\StaffRequest;
use App\Entity\SalaryPayment;
use App\Entity\Shift;
use App\Enum\PaymentMethod;
use App\Exception\BusinessRuleException;
use App\Service\Hr\ArabicWords;
use App\Service\Hr\FrenchWords;
use App\Service\Money;
use App\Service\Payroll\PayrollRates;
use App\Service\Payroll\StaffDays;
use App\Service\Payroll\TunisianHolidays;
use App\Service\Payroll\TunisianPayroll;
use App\Service\Reading\DocumentReader;
use App\Service\Reading\ReadingFailed;
use Symfony\Component\HttpFoundation\File\UploadedFile;
use Symfony\Component\PasswordHasher\Hasher\UserPasswordHasherInterface;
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
    /** Motifs du CDD (Code du travail, art. 6-4), en français et tels qu'écrits dans le contrat. */
    public const CDD_REASONS = [
        'increase' => ['fr' => 'Surcroît exceptionnel de travail', 'ar' => 'زيادة غير عادية في حجم العمل'],
        'replacement' => ['fr' => 'Remplacement d\'un salarié absent', 'ar' => 'تعويض عامل قار متغيب وقتيا عن العمل'],
        'seasonal' => ['fr' => 'Travail saisonnier (été, Ramadan…)', 'ar' => 'القيام بأشغال موسمية'],
        'urgent' => ['fr' => 'Travaux urgents', 'ar' => 'القيام بأشغال أكيدة'],
        'agreement' => ['fr' => 'Accord des deux parties (4 ans au plus)', 'ar' => 'اتفاق الطرفين في حدود أربع سنوات'],
    ];

    /**
     * Motifs plus proposés pour un nouveau contrat : la réforme du Code du travail de 2025 réserve le CDD à des cas précis
     * (à faire confirmer par un juriste). Les contrats déjà écrits avec ce motif restent lisibles.
     */
    public const CDD_REASONS_WITHDRAWN = ['agreement'];

    /** Pour la liste des salaires : le net du bulletin quand il y a des absences. */
    private ?StaffDays $staffDays = null;

    private const MONTHS = ['', 'janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre'];

    #[Route('/payroll', methods: ['GET'])]
    public function month(Request $request, StaffDays $staffDays): JsonResponse
    {
        $this->staffDays = $staffDays;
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
            'closed' => [] !== $this->closedSlips($month),
        ]);
    }

    /**
     * Tous les salariés du café, en poste ou sortis, pour la liste des Ressources humaines (recherche, filtre).
     * Un salarié est « sorti » s'il a une date de départ ou s'il n'est plus actif.
     */
    #[Route('/payroll/people', methods: ['GET'])]
    public function people(): JsonResponse
    {
        $people = [];
        foreach ($this->em->getRepository(Employee::class)->findBy(['cafe' => $this->cafe()], ['name' => 'ASC']) as $employee) {
            $left = null !== $employee->getLeftOn() || !$employee->isActive();
            $people[] = [
                'employeeId' => $employee->getId(), 'name' => $employee->getName(), 'role' => $employee->getRole(), 'phone' => $employee->getPhone(),
                'contractType' => $employee->getContractType(), 'contractLabel' => Employee::CONTRACTS[$employee->getContractType()],
                'contractEnd' => $employee->getContractEnd()?->format('Y-m-d'), 'hiredOn' => $employee->getHiredOn()?->format('Y-m-d'),
                'monthlySalary' => $employee->getMonthlySalary(),
                'left' => $left, 'leftOn' => $employee->getLeftOn()?->format('Y-m-d'),
                'exitReasonLabel' => null === $employee->getExitReason() ? null : Employee::EXIT_REASONS[$employee->getExitReason()] ?? null,
            ];
        }
        // En poste d'abord, puis les sortis ; par nom dans chaque groupe
        usort($people, static fn (array $a, array $b) => [$a['left'], mb_strtolower($a['name'])] <=> [$b['left'], mb_strtolower($b['name'])]);

        return $this->json(['employees' => $people]);
    }

    /** Salaire du mois : { month, salary, note? } */
    #[Route('/payroll/{employeeId}', methods: ['PUT'], requirements: ['employeeId' => '\d+'])]
    public function setSalary(int $employeeId, Request $request, StaffDays $staffDays): JsonResponse
    {
        $this->staffDays = $staffDays;
        $employee = $this->own(Employee::class, $employeeId);
        $in = Payload::fromRequest($request);
        $month = self::monthOf($in->string('month'));
        $this->assertOpen($month);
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
    public function pay(Request $request, \App\Service\Payroll\SalaryPayments $salaryPayments, StaffDays $staffDays): JsonResponse
    {
        $this->staffDays = $staffDays;
        $in = Payload::fromRequest($request);
        $employee = $this->own(Employee::class, $in->int('employeeId'));
        $kind = $in->string('kind', SalaryPayment::ADVANCE);
        if (!\in_array($kind, [SalaryPayment::ADVANCE, SalaryPayment::BALANCE, SalaryPayment::WEEK], true)) {
            throw new BusinessRuleException(['Type de versement attendu : avance (advance), semaine (week) ou solde (balance).']);
        }
        $date = $in->date('date') ?? new \DateTimeImmutable('today');
        $month = self::monthOf($in->string('month') ?? $date->format('Y-m'));
        $method = PaymentMethod::tryFrom((string) $in->string('paymentMethod', 'cash'))
            ?? throw new BusinessRuleException(['Mode de paiement inconnu.']);

        // Sans salaire confirmé pour le mois, le reste à payer suit le net du bulletin (et non le salaire de la fiche)
        $salaryPayments->useBulletinNet($employee, $month, $this->bulletinNet($employee, $month));
        // Avance étalée sur plusieurs salaires : { kind: advance, amount, months: 2..6 }
        $spread = $in->int('months') ?? 1;
        if (SalaryPayment::ADVANCE === $kind && $spread > 1) {
            $parts = $salaryPayments->paySpread($employee, $month, $in->positiveInt('amount') ?? 0, $spread, $date, $method, self::label(...));
            $first = self::payment($parts[0]);

            return $this->json(['amount' => array_sum(array_map(static fn ($p) => $p->getAmount(), $parts)), 'months' => \count($parts),
                'parts' => array_map(self::payment(...), $parts)] + $first + ['id' => $first['id']], 201);
        }
        $payment = SalaryPayment::WEEK === $kind
            ? $salaryPayments->payWeek($employee, $month, ($in->date('weekStart') ?? throw new BusinessRuleException(['Indiquez la semaine à payer.']))->modify('monday this week'), $date, $method)
            : $salaryPayments->pay($employee, $month, $kind, $in->positiveInt('amount'), $date, $method, self::label($month));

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
        // Mois clôturé : le bulletin remis est figé, il ne change plus
        $closed = $this->closedSlip($employee, $month);
        $data = null !== $closed
            ? $closed->getData() + ['closed' => ['at' => $closed->getClosedAt()->format(\DATE_ATOM), 'by' => $closed->getClosedBy()]]
            : $this->payslipData($employee, $month, $staffDays) + ['closed' => null];
        $data['payments'] = $this->paymentDates($employee, $month);

        if ('html' === $query->string('format')) {
            return $this->render('payroll/payslip.html.twig', ['p' => $data]);
        }

        return $this->json($data);
    }

    /**
     * Espace salarié : ses bulletins remis (mois clôturés, figés) et son solde de congés.
     * Le compte doit être relié à une fiche salarié ; il ne voit jamais celles des autres.
     */
    #[Route('/my-payslips', methods: ['GET'])]
    public function myPayslips(StaffDays $staffDays): JsonResponse
    {
        $employee = $this->myEmployee();
        $slips = null === $employee ? [] : $this->em->getRepository(ClosedPayslip::class)->findBy(['employee' => $employee], ['month' => 'DESC'], 24);

        return $this->json([
            'linked' => null !== $employee,
            'payslips' => array_map(static fn (ClosedPayslip $c) => [
                'month' => $c->getMonth(), 'label' => self::label($c->getMonth()),
                'gross' => $c->getData()['slip']['gross'] ?? null, 'net' => $c->getData()['slip']['net'] ?? null,
                'closedAt' => $c->getClosedAt()->format(\DATE_ATOM),
            ], $slips),
            'leave' => null === $employee ? null : $staffDays->leaveBalance($employee, new \DateTimeImmutable('today')),
        ]);
    }

    /** Un bulletin remis au salarié connecté : ?format=html pour l'imprimer. */
    #[Route('/my-payslips/{month}', methods: ['GET'], requirements: ['month' => '\d{4}-\d{2}'])]
    public function myPayslip(string $month, Request $request): Response
    {
        $employee = $this->myEmployee();
        $closed = null === $employee ? null : $this->closedSlip($employee, $month);
        if (null === $closed) {
            throw $this->createNotFoundException();
        }
        $data = $closed->getData() + ['closed' => ['at' => $closed->getClosedAt()->format(\DATE_ATOM), 'by' => $closed->getClosedBy()]];
        $data['payments'] = $this->paymentDates($employee, $month);

        return 'html' === $request->query->get('format') ? $this->render('payroll/payslip.html.twig', ['p' => $data]) : $this->json($data);
    }

    /**
     * Versements du mois avec leur date : le bulletin doit porter la date de paiement (Code du travail, art. 143).
     * Lus au moment de l'affichage, car un mois clôturé peut être payé ensuite.
     *
     * @return list<array{paidOn: string, kind: string, amount: int}>
     */
    private function paymentDates(Employee $employee, string $month): array
    {
        return array_map(static fn (SalaryPayment $p) => ['paidOn' => $p->getPaidOn()->format('Y-m-d'), 'kind' => $p->getKind(), 'amount' => $p->getAmount()], $this->payments($month, $employee));
    }

    private function myEmployee(): ?Employee
    {
        $user = $this->getUser();
        $employee = $user instanceof \App\Entity\User ? $user->getEmployee() : null;

        return null !== $employee && $employee->getCafe() === $this->cafe() ? $employee : null;
    }

    /** @return array<string, mixed> le bulletin calculé, prêt à afficher ou à figer */
    private function payslipData(Employee $employee, string $month, StaffDays $staffDays): array
    {
        $contract = $employee->getMonthlySalary() ?? throw new BusinessRuleException([sprintf('Renseignez d\'abord le salaire mensuel de %s dans sa fiche (Équipe).', $employee->getName())]);
        [$slip, $days] = $this->computeSlip($employee, $month, $staffDays);
        $payroll = $this->payrolls($month)[$employee->getId()] ?? null;
        $paid = array_sum(array_map(static fn (SalaryPayment $p) => $p->getAmount(), $this->payments($month, $employee)));

        $notes = [];
        if (null !== $days['exit']) {
            $notes[] = sprintf('Bulletin de sortie : dernier jour travaillé le %s. Seuls les jours travaillés du mois sont payés ; le solde de tout compte ajoute les congés non pris%s.',
                (new \DateTimeImmutable($days['exit']['leftOn']))->format('d/m/Y'), $days['exit']['severance'] > 0 ? ', le préavis et l\'indemnité de licenciement' : ($days['exit']['noticePay'] > 0 ? ' et le préavis' : ''));
        }
        if ($days['sick'] > 0) {
            $notes[] = 'Arrêt maladie : ces journées ne sont pas payées par l\'employeur ; le salarié peut demander les indemnités journalières à la CNSS avec son certificat.';
        }
        if ($days['absences'] > 0) {
            $notes[] = sprintf('Absences notées au planning sans demande acceptée : %s.', implode(', ', array_map(static fn (string $d) => (new \DateTimeImmutable($d))->format('d/m'), $days['absenceDates'])));
        }
        if ([] !== $days['holidaysWorked']) {
            $notes[] = sprintf('Jours fériés travaillés : %s. Ils sont payés en plus du salaire du mois (à vérifier avec votre convention collective).',
                implode(', ', array_map(static fn (string $d) => (new \DateTimeImmutable($d))->format('d/m').' ('.TunisianHolidays::name(new \DateTimeImmutable($d)).')', $days['holidaysWorked'])));
        } elseif ([] !== $days['holidays']) {
            $notes[] = sprintf('Jours fériés du mois (payés, non décomptés des congés) : %s.', implode(', ', array_map(static fn (string $d, string $n) => (new \DateTimeImmutable($d))->format('d/m').' '.$n, array_keys($days['holidays']), $days['holidays'])));
        }
        if ('sivp' === $employee->getContractType()) {
            $notes[] = 'Stage SIVP : indemnité de stage sans retenue CNSS ni impôt ; la couverture sociale est prise en charge par l\'État. À faire valider par votre comptable.';
        } elseif ('karama' === $employee->getContractType()) {
            $notes[] = 'Contrat Karama : la part patronale CNSS est prise en charge par l\'État pendant la durée prévue ; le salarié cotise normalement. À faire valider par votre comptable.';
        }
        if ($days['presenceLost']) {
            $notes[] = 'Prime de présence non versée ce mois : absence non justifiée.';
        }
        if (null !== ($days['hiredOn'] ?? null)) {
            $notes[] = sprintf('Mois d\'embauche : payé à partir du %s (%d jour(s) avant l\'arrivée non payés).', (new \DateTimeImmutable($days['hiredOn']))->format('d/m/Y'), (int) $slip['outsideDays']);
        }
        $smig = TunisianPayroll::smig($month, $employee->getWeeklyHours(), $this->cafe()->getPayrollRates());
        if ((int) $slip['baseGross'] < $smig) {
            $notes[] = sprintf('Attention : le salaire de base brut (%s DT) est sous le SMIG de référence (%s DT pour %d h par semaine). Vérifiez le contrat.',
                Money::format((int) $slip['baseGross']), Money::format($smig), min(48, $employee->getWeeklyHours() ?: 48));
        }
        if (null !== ($gridNote = $this->gridWarning($employee, (int) $slip['baseGross']))) {
            $notes[] = 'Attention : '.lcfirst($gridNote);
        }
        if (null === $this->cafe()->getEmployerCnss() || null === $this->cafe()->getAddress()) {
            $notes[] = 'Complétez l\'adresse de l\'établissement et le n° CNSS employeur (Salariés et contrats › Informations employeur) pour qu\'ils figurent sur le bulletin.';
        }
        $rates = TunisianPayroll::ratesFor($month, $this->cafe()->getPayrollRates());
        $notes[] = sprintf('Calcul indicatif selon le barème en vigueur en %s (%s : CNSS %s %%, IRPP, CSS %s %%) : à faire valider par votre comptable.',
            self::label($month), $rates['label'], str_replace('.', ',', (string) ($rates['cnssEmployee'] * 100)), str_replace('.', ',', (string) ($rates['cssRate'] * 100)));

        $data = [
            'month' => $month,
            'monthLabel' => self::label($month),
            'cafe' => ['name' => $this->cafe()->getName(), 'taxId' => $this->cafe()->getTaxId(), 'address' => $this->cafe()->getAddress(), 'employerCnss' => $this->cafe()->getEmployerCnss()],
            'employee' => [
                'id' => $employee->getId(), 'name' => $employee->getName(), 'role' => $employee->getRole(), 'phone' => $employee->getPhone(),
                'hiredOn' => $employee->getHiredOn()?->format('Y-m-d'), 'cnssNumber' => $employee->getCnssNumber(),
                'headOfFamily' => $employee->isHeadOfFamily(), 'children' => $employee->getChildren(),
                'salaryBasis' => $employee->getSalaryBasis(), 'contractSalary' => $contract,
                'category' => $employee->getCategory(), 'contractType' => $employee->getContractType(),
                'contractLabel' => Employee::CONTRACTS[$employee->getContractType()], 'contractEnd' => $employee->getContractEnd()?->format('Y-m-d'),
            ],
            'extra' => self::extraView($this->extra($employee, $month)),
            // Avances déjà versées sur le mois : retirées de ce qu'il reste à payer
            'advances' => $advances = array_sum(array_map(static fn (SalaryPayment $p) => SalaryPayment::ADVANCE === $p->getKind() ? $p->getAmount() : 0, $this->payments($month, $employee))),
            'tips' => $tipsOnSlip = (new \App\Service\Hr\Tips($this->em))->forPayslip($employee, $month),
            // Les pourboires sont déjà dans le brut, donc dans le net
            'netToPay' => max(0, (int) $slip['net'] - $advances),
            // Heures en plus de l'horaire du contrat, semaine par semaine, d'après le planning (sans les absences notées)
            'overtimeFromPlanning' => $this->overtimeFromPlanning($employee, $month),
            'smig' => $smig,
            'hours' => intdiv($this->plannedMinutes($month)[$employee->getId()] ?? 0, 60),
            'days' => [
                'working' => TunisianPayroll::WORKING_DAYS,
                'leave' => $days['leave'], 'unpaid' => $days['unpaid'], 'sick' => $days['sick'], 'absences' => $days['absences'],
                'paid' => $days['paidByDay']['paid'] ?? TunisianPayroll::WORKING_DAYS - $slip['unpaidDays'] - $slip['outsideDays'],
                'byDay' => $days['paidByDay'],
            ],
            'exit' => $days['exit'],
            'requests' => array_map(static fn ($r) => [
                'id' => $r->getId(), 'kind' => $r->getKind(), 'start' => $r->getStartDate()->format('Y-m-d'), 'end' => $r->getEndDate()->format('Y-m-d'),
            ], $days['requests']),
            'slip' => $slip,
            'lines' => TunisianPayroll::lines($slip),
            'brackets' => TunisianPayroll::brackets((int) $slip['annualBase']),
            'reverse' => 'gross' === $employee->getSalaryBasis() ? null : TunisianPayroll::reverse($contract, $employee->isHeadOfFamily(), $employee->getChildren(), self::regime($employee)),
            'leaveBalance' => $staffDays->leaveBalance($employee, (new \DateTimeImmutable($month.'-01'))->modify('last day of this month')),
            'confirmedSalary' => $payroll?->getSalary(),
            'paid' => $paid,
            'notes' => $notes,
        ];

        return $data;
    }

    /**
     * Clôturer le mois : { month }. Les bulletins de tous les salariés payés ce mois-là sont figés tels quels
     * (preuve en cas de contrôle) ; ensuite, plus rien ne change pour ce mois : une correction passe sur le mois suivant.
     */
    #[Route('/payroll/close', methods: ['POST'])]
    public function close(Request $request, StaffDays $staffDays): JsonResponse
    {
        $month = self::monthOf(Payload::fromRequest($request)->string('month'));
        if ($month > (new \DateTimeImmutable('today'))->format('Y-m')) {
            throw new BusinessRuleException(['On ne peut pas clôturer un mois qui n\'a pas encore commencé.']);
        }
        if ([] !== $this->closedSlips($month)) {
            throw new BusinessRuleException([sprintf('La paie de %s est déjà clôturée.', self::label($month))]);
        }
        if (!$this->run($month)->isValidated()) {
            throw new BusinessRuleException([sprintf('Validez d\'abord la paie de %s (étape « Valider ») : on ne clôture que des bulletins vérifiés et validés.', self::label($month))]);
        }
        $user = $this->getUser();
        $closed = $this->closeMonth($month, $staffDays, $user instanceof \App\Entity\User ? $user->getName() : null);
        if ([] === $closed) {
            throw new BusinessRuleException(['Aucun bulletin à clôturer ce mois-ci : renseignez d\'abord les salaires dans les fiches.']);
        }
        $this->em->flush();

        return $this->json(['month' => $month, 'monthLabel' => self::label($month), 'closed' => $closed, 'totalNet' => array_sum(array_column($closed, 'net'))], 201);
    }

    /**
     * Fige les bulletins du mois (sans contrôle de validation : c'est à l'appelant de le faire).
     * Sert aussi aux comptes de démonstration, pour des mois passés déjà clôturés.
     *
     * @return list<array{employeeId: int|null, name: string, net: int}>
     */
    public function closeMonth(string $month, StaffDays $staffDays, ?string $by): array
    {
        $closed = [];
        foreach ($this->payableEmployees($month) as $employee) {
            $data = $this->payslipData($employee, $month, $staffDays);
            $this->em->persist(new ClosedPayslip($employee, $month, $data, $by));
            // Le net figé devient le salaire du mois (s'il n'est pas inférieur à ce qui est déjà versé)
            $net = (int) $data['slip']['net'];
            $payroll = $this->payrolls($month)[$employee->getId()] ?? null;
            if (null === $payroll) {
                $this->em->persist($payroll = new Payroll($employee, $month, $net));
            }
            if ($net >= (int) $data['paid']) {
                $payroll->update($net, 'Bulletin clôturé');
            }
            $closed[] = ['employeeId' => $employee->getId(), 'name' => $employee->getName(), 'net' => $net];
        }

        return $closed;
    }

    /**
     * Bulletins d'une période de paie, en liste : un bulletin par salarié payé ce mois-là
     * (figé si le mois est clôturé, sinon calculé du jour), avec les totaux de la période.
     */
    #[Route('/payroll/payslips', methods: ['GET'])]
    public function payslips(Request $request, StaffDays $staffDays): JsonResponse
    {
        $month = self::monthOf(Payload::fromArray($request->query->all())->string('month'));
        ['closed' => $closed, 'slips' => $slips] = $this->monthSlips($month, $staffDays);
        $rows = [];
        foreach ($slips as $employeeId => $d) {
            $slip = $d['slip'] ?? [];
            $rows[] = [
                'employeeId' => $employeeId, 'name' => $d['employee']['name'] ?? '', 'role' => $d['employee']['role'] ?? null,
                'contractLabel' => $d['employee']['contractLabel'] ?? null,
                'gross' => (int) ($slip['gross'] ?? 0), 'cnss' => (int) ($slip['cnss'] ?? 0),
                'tax' => (int) ($slip['irpp'] ?? 0) + (int) ($slip['css'] ?? 0), 'net' => (int) ($slip['net'] ?? 0),
                'employerCost' => (int) ($slip['employerCost'] ?? 0), 'unpaidDays' => (int) ($slip['unpaidDays'] ?? 0),
                'netToPay' => (int) ($d['netToPay'] ?? 0), 'paid' => (int) ($d['paid'] ?? 0), 'exit' => null !== ($d['exit'] ?? null),
            ];
        }
        usort($rows, static fn (array $a, array $b) => mb_strtolower($a['name']) <=> mb_strtolower($b['name']));
        $sum = static fn (string $k) => array_sum(array_column($rows, $k));

        return $this->json([
            'month' => $month, 'monthLabel' => self::label($month), 'closed' => $closed, 'payslips' => $rows,
            'totals' => ['gross' => $sum('gross'), 'cnss' => $sum('cnss'), 'tax' => $sum('tax'), 'net' => $sum('net'), 'employerCost' => $sum('employerCost')],
        ]);
    }

    /** Le mois est-il clôturé ? { month, closed, closedAt, count } */
    #[Route('/payroll/close', methods: ['GET'])]
    public function closeStatus(Request $request): JsonResponse
    {
        $month = self::monthOf(Payload::fromArray($request->query->all())->string('month'));
        $slips = $this->closedSlips($month);

        return $this->json(['month' => $month, 'monthLabel' => self::label($month), 'closed' => [] !== $slips,
            'closedAt' => [] === $slips ? null : $slips[0]->getClosedAt()->format(\DATE_ATOM), 'closedBy' => [] === $slips ? null : $slips[0]->getClosedBy(), 'count' => \count($slips)]);
    }

    private function closedSlip(Employee $employee, string $month): ?ClosedPayslip
    {
        return $this->em->getRepository(ClosedPayslip::class)->findOneBy(['employee' => $employee, 'month' => $month]);
    }

    /** @return list<Employee> salariés payés ce mois-là : salaire connu, embauchés avant la fin du mois, pas partis avant son début */
    private function payableEmployees(string $month): array
    {
        return array_values(array_filter(
            $this->em->getRepository(Employee::class)->findBy(['cafe' => $this->cafe()], ['name' => 'ASC']),
            static function (Employee $e) use ($month): bool {
                $leftOn = $e->getLeftOn();
                $hired = $e->getHiredOn();

                return null !== $e->getMonthlySalary()
                    && (null !== $leftOn ? $leftOn->format('Y-m') >= $month : $e->isActive())
                    && (null === $hired || $hired->format('Y-m') <= $month);
            },
        ));
    }

    /**
     * Salariés dont la paie de ce mois est attendue : sans date d'entrée, pas les mois d'avant l'ajout de leur fiche.
     *
     * @return list<Employee>
     */
    private function expectedEmployees(string $month): array
    {
        return array_values(array_filter($this->payableEmployees($month), static fn (Employee $e) => $e->getPayExpectedFrom()->format('Y-m') <= $month));
    }

    /**
     * Bulletins d'un mois pour les déclarations : le bulletin figé s'il est clôturé, sinon le calcul du jour.
     *
     * @return array{closed: bool, slips: array<int, array<string, mixed>>} par id de salarié
     */
    private function monthSlips(string $month, StaffDays $staffDays): array
    {
        $closed = $this->closedSlips($month);
        if ([] !== $closed) {
            $slips = [];
            foreach ($closed as $c) {
                $slips[$c->getEmployee()->getId()] = $c->getData();
            }

            return ['closed' => true, 'slips' => $slips];
        }
        $slips = [];
        foreach ($this->payableEmployees($month) as $employee) {
            $slips[$employee->getId()] = $this->payslipData($employee, $month, $staffDays);
        }

        return ['closed' => false, 'slips' => $slips];
    }

    /**
     * Bulletins d'un mois pour la comptabilité et le bilan : figés s'il est clôturé, sinon calculés (estimation).
     * Un salarié dont le bulletin ne peut pas être calculé est ignoré au lieu de bloquer l'état.
     *
     * @return array{closed: bool, slips: list<array<string, mixed>>}
     */
    public function slipsForAccounting(string $month, StaffDays $staffDays): array
    {
        $closed = $this->closedSlips($month);
        if ([] !== $closed) {
            return ['closed' => true, 'slips' => array_values(array_map(static fn (ClosedPayslip $c) => $c->getData(), $closed))];
        }
        $slips = [];
        foreach ($this->expectedEmployees($month) as $employee) {
            try {
                $slips[] = $this->payslipData($employee, $month, $staffDays);
            } catch (BusinessRuleException) {
                continue;
            }
        }

        return ['closed' => false, 'slips' => $slips];
    }

    /**
     * Pour le comptable : récapitulatif de la déclaration CNSS du trimestre (salaires bruts déclarés par mois, cotisations).
     * ?year=2026&quarter=4, format=html (à imprimer) ou csv (tableur). Ce n'est pas le fichier officiel de télédéclaration.
     */
    #[Route('/payroll/declarations/cnss', methods: ['GET'])]
    public function cnssDeclaration(Request $request, StaffDays $staffDays): Response
    {
        $q = Payload::fromArray($request->query->all());
        $today = new \DateTimeImmutable('today');
        $year = $q->int('year') ?? (int) $today->format('Y');
        $quarter = $q->int('quarter') ?? intdiv((int) $today->format('n') - 1, 3) + 1;
        if ($quarter < 1 || $quarter > 4 || $year < 2000 || $year > 2100) {
            throw new BusinessRuleException(['Trimestre attendu : 1 à 4.']);
        }
        $months = array_map(static fn (int $k) => sprintf('%d-%02d', $year, ($quarter - 1) * 3 + $k), [1, 2, 3]);
        $rows = [];
        $closedMonths = [];
        foreach ($months as $i => $month) {
            if ($month > $today->format('Y-m')) {
                continue;
            }
            $data = $this->monthSlips($month, $staffDays);
            if ($data['closed']) {
                $closedMonths[] = $month;
            }
            foreach ($data['slips'] as $id => $p) {
                $slip = $p['slip'];
                // SIVP : pas de cotisation CNSS, pas de ligne
                if (0 === (int) $slip['cnss'] && 0 === (int) ($slip['cnssEmployer'] ?? 0)) {
                    continue;
                }
                $rows[$id] ??= ['employeeId' => $id, 'name' => $p['employee']['name'], 'cnssNumber' => $p['employee']['cnssNumber'],
                    'contract' => $p['employee']['contractLabel'] ?? null, 'gross' => [0, 0, 0], 'total' => 0, 'employee' => 0, 'employer' => 0];
                // L'indemnité de licenciement n'est pas soumise à cotisation
                $base = (int) $slip['gross'] - (int) ($slip['severance'] ?? 0);
                $rows[$id]['gross'][$i] += $base;
                $rows[$id]['total'] += $base;
                $rows[$id]['employee'] += (int) $slip['cnss'];
                $rows[$id]['employer'] += (int) ($slip['cnssEmployer'] ?? 0);
            }
        }
        usort($rows, static fn ($a, $b) => strcmp($a['name'], $b['name']));
        $missing = array_values(array_map(static fn ($r) => $r['name'], array_filter($rows, static fn ($r) => null === $r['cnssNumber'] || '' === $r['cnssNumber'])));
        $result = [
            'year' => $year, 'quarter' => $quarter,
            'months' => array_map(static fn (string $m) => ['month' => $m, 'label' => self::label($m)], $months),
            'cafe' => ['name' => $this->cafe()->getName(), 'employerCnss' => $this->cafe()->getEmployerCnss(), 'taxId' => $this->cafe()->getTaxId(), 'address' => $this->cafe()->getAddress()],
            'rows' => array_values($rows),
            'totals' => [
                'gross' => array_map(static fn (int $i) => array_sum(array_map(static fn ($r) => $r['gross'][$i], $rows)), [0, 1, 2]),
                'total' => array_sum(array_column($rows, 'total')), 'employee' => array_sum(array_column($rows, 'employee')), 'employer' => array_sum(array_column($rows, 'employer')),
            ],
            'final' => \count($closedMonths) === 3,
            'notes' => array_values(array_filter([
                \count($closedMonths) < 3 ? 'Chiffres provisoires : clôturez les trois mois du trimestre pour figer les montants.' : null,
                [] !== $missing ? sprintf('N° CNSS manquant pour : %s (à compléter dans la fiche du salarié).', implode(', ', $missing)) : null,
                null === $this->cafe()->getEmployerCnss() ? 'Ajoutez le n° CNSS employeur (Salariés et contrats › Informations employeur).' : null,
                'Récapitulatif à remettre à votre comptable ou à recopier sur le portail de la CNSS : ce n\'est pas le fichier officiel de télédéclaration. '.$this->cnssRatesNote($months).' Les stagiaires SIVP ne sont pas déclarés.',
            ])),
        ];

        return $this->declarationResponse($request, $result, 'cnss', sprintf('declaration-cnss-%d-T%d', $year, $quarter),
            array_merge([['Salarié', 'N° CNSS', 'Contrat', ...array_map(static fn ($m) => 'Brut '.$m['label'], $result['months']), 'Total brut', 'Part salarié', 'Part employeur']],
                array_map(static fn ($r) => [$r['name'], $r['cnssNumber'], $r['contract'], ...array_map([Money::class, 'format'], $r['gross']), Money::format($r['total']), Money::format($r['employee']), Money::format($r['employer'])], $result['rows'])));
    }

    /**
     * Pour le comptable : état des retenues à la source (IRPP et CSS) de l'année, mois par mois et par salarié.
     * ?year=2026, format=html ou csv.
     */
    #[Route('/payroll/declarations/irpp', methods: ['GET'])]
    public function irppStatement(Request $request, StaffDays $staffDays): Response
    {
        $year = Payload::fromArray($request->query->all())->int('year') ?? (int) (new \DateTimeImmutable('today'))->format('Y');
        $result = $this->irppYear($year, $staffDays);
        $months = $result['months'];

        return $this->declarationResponse($request, $result, 'irpp', sprintf('retenues-irpp-%d', $year),
            array_merge([['Mois', 'Salariés', 'Brut', 'Imposable', 'IRPP retenu', 'CSS retenue', 'À reverser']],
                array_map(static fn ($r) => [$r['label'], $r['people'], Money::format($r['gross']), Money::format($r['taxable']), Money::format($r['irpp']), Money::format($r['css']), Money::format($r['irpp'] + $r['css'])], $months),
                [[]],
                [['Salarié', 'Mois payés', 'Brut', 'Imposable', 'IRPP retenu', 'CSS retenue', 'Net payé']],
                array_map(static fn ($r) => [$r['name'], $r['months'], Money::format($r['gross']), Money::format($r['taxable']), Money::format($r['irpp']), Money::format($r['css']), Money::format($r['net'])], $result['people'])));
    }

    /**
     * Certificat de retenue à la source sur salaires de l'année (?year=2026), à remettre au salarié (HTML à imprimer).
     * Modèle simplifié : à vérifier avec le modèle de l'administration fiscale, à signer et cacheter.
     */
    #[Route('/payroll/{employeeId}/withholding-certificate', methods: ['GET'], requirements: ['employeeId' => '\d+'])]
    public function withholdingCertificate(int $employeeId, Request $request, StaffDays $staffDays): Response
    {
        $employee = $this->own(Employee::class, $employeeId);
        $year = Payload::fromArray($request->query->all())->int('year') ?? (int) (new \DateTimeImmutable('today'))->format('Y') - 1;
        $result = $this->irppYear($year, $staffDays);
        $person = array_values(array_filter($result['people'], static fn ($p) => $p['employeeId'] === $employeeId))[0] ?? null;
        if (null === $person) {
            throw new BusinessRuleException([sprintf('Aucun salaire versé à %s en %d.', $employee->getName(), $year)]);
        }

        return $this->render('payroll/withholding_certificate.html.twig', [
            'd' => $result, 'p' => $person, 'employee' => $employee, 'today' => new \DateTimeImmutable('today'),
            'owner' => $this->getUser() instanceof \App\Entity\User ? $this->getUser()->getDisplayName() : '',
        ]);
    }

    /** Retenues de l'année, par mois et par salarié (les mois à venir sont ignorés). */
    private function irppYear(int $year, StaffDays $staffDays): array
    {
        $today = new \DateTimeImmutable('today');
        if ($year < 2000 || $year > 2100) {
            throw new BusinessRuleException(['Année invalide.']);
        }
        $months = [];
        $people = [];
        $closedCount = 0;
        for ($m = 1; $m <= 12; ++$m) {
            $month = sprintf('%d-%02d', $year, $m);
            if ($month > $today->format('Y-m')) {
                break;
            }
            $data = $this->monthSlips($month, $staffDays);
            $closedCount += $data['closed'] ? 1 : 0;
            $row = ['month' => $month, 'label' => self::label($month), 'closed' => $data['closed'], 'gross' => 0, 'taxable' => 0, 'irpp' => 0, 'css' => 0, 'people' => 0];
            foreach ($data['slips'] as $id => $p) {
                $slip = $p['slip'];
                $row['gross'] += (int) $slip['gross'];
                $row['taxable'] += (int) $slip['taxable'];
                $row['irpp'] += (int) $slip['irpp'];
                $row['css'] += (int) $slip['css'];
                ++$row['people'];
                $people[$id] ??= ['employeeId' => $id, 'name' => $p['employee']['name'], 'months' => 0, 'gross' => 0, 'taxable' => 0, 'irpp' => 0, 'css' => 0, 'net' => 0];
                ++$people[$id]['months'];
                foreach (['gross', 'taxable', 'irpp', 'css', 'net'] as $k) {
                    $people[$id][$k] += (int) $slip[$k];
                }
            }
            $months[] = $row;
        }
        usort($people, static fn ($a, $b) => strcmp($a['name'], $b['name']));
        $sum = static fn (array $rows, string $k) => array_sum(array_column($rows, $k));
        $result = [
            'year' => $year,
            'cafe' => ['name' => $this->cafe()->getName(), 'employerCnss' => $this->cafe()->getEmployerCnss(), 'taxId' => $this->cafe()->getTaxId(), 'address' => $this->cafe()->getAddress()],
            'months' => $months,
            'people' => array_values($people),
            'totals' => ['gross' => $sum($months, 'gross'), 'taxable' => $sum($months, 'taxable'), 'irpp' => $sum($months, 'irpp'), 'css' => $sum($months, 'css')],
            'final' => $closedCount === \count($months) && [] !== $months,
            'notes' => array_values(array_filter([
                $closedCount < \count($months) ? 'Les mois non clôturés sont provisoires.' : null,
                null === $this->cafe()->getTaxId() ? 'Ajoutez le matricule fiscal de l\'établissement (Salariés et contrats › Informations employeur).' : null,
                'Montants à reverser chaque mois avec la déclaration mensuelle des impôts, et à reprendre dans la déclaration annuelle de l\'employeur. À faire valider par votre comptable.',
            ])),
        ];

        return $result;
    }

    /** @param list<list<mixed>> $csv lignes du tableur */
    private function declarationResponse(Request $request, array $result, string $template, string $file, array $csv): Response
    {
        $format = $request->query->get('format');
        if ('html' === $format) {
            return $this->render('payroll/declaration_'.$template.'.html.twig', ['d' => $result]);
        }
        if ('csv' === $format) {
            $out = fopen('php://temp', 'r+');
            fwrite($out, "\u{FEFF}");
            foreach ($csv as $line) {
                fputcsv($out, array_map(static fn ($v) => (string) $v, $line), ';', '"', '');
            }
            rewind($out);
            $response = new Response((string) stream_get_contents($out));
            $response->headers->set('Content-Type', 'text/csv; charset=UTF-8');
            $response->headers->set('Content-Disposition', 'attachment; filename="'.$file.'.csv"');

            return $response;
        }

        return $this->json($result);
    }

    /** @return list<ClosedPayslip> */
    private function closedSlips(string $month): array
    {
        return $this->em->getRepository(ClosedPayslip::class)->findBy(['cafe' => $this->cafe(), 'month' => $month]);
    }

    /** Refuse toute modification d'un mois déjà clôturé. */
    private function assertOpen(string $month): void
    {
        if ([] !== $this->closedSlips($month)) {
            throw new BusinessRuleException([sprintf('La paie de %s est clôturée : les bulletins remis ne changent plus. Faites la correction sur le mois suivant.', self::label($month))]);
        }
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
        $this->assertOpen($month);
        $this->applySalaryChanges($month);
        $payrolls = $this->payrolls($month);
        $computed = [];
        $missing = [];
        foreach ($this->em->getRepository(Employee::class)->findBy(['cafe' => $this->cafe()], ['name' => 'ASC']) as $employee) {
            // Salariés présents, et ceux qui partent ce mois-ci (paie de sortie) ; pas après leur départ
            $leftOn = $employee->getLeftOn();
            if (null !== $leftOn ? $leftOn->format('Y-m') < $month : !$employee->isActive()) {
                continue;
            }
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
        $user = $this->getUser();
        $this->run($month)->computed($user instanceof User ? $user->getId() : null, $user instanceof User ? $user->getName() : null);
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

    /**
     * Fiche RH d'un salarié : contrat, primes, congés, demandes et les 12 derniers bulletins (net calculé, salaire confirmé, versé).
     * ?month=AAAA-MM : dernier mois de la liste.
     */
    #[Route('/payroll/{employeeId}/hr', methods: ['GET'], requirements: ['employeeId' => '\d+'])]
    public function hr(int $employeeId, Request $request, StaffDays $staffDays): JsonResponse
    {
        $employee = $this->own(Employee::class, $employeeId);
        $this->applySalaryChanges((new \DateTimeImmutable('today'))->format('Y-m'));
        $last = self::monthOf(Payload::fromArray($request->query->all())->string('month'));
        if (null !== $employee->getLeftOn() && $employee->getLeftOn()->format('Y-m') < $last) {
            $last = $employee->getLeftOn()->format('Y-m');
        }
        $months = [];
        for ($k = 0; $k < 12; ++$k) {
            $month = (new \DateTimeImmutable($last.'-01'))->modify("-$k months")->format('Y-m');
            if (null !== $employee->getHiredOn() && $month < $employee->getHiredOn()->format('Y-m')) {
                break;
            }
            $slip = null === $employee->getMonthlySalary() ? null : $this->computeSlip($employee, $month, $staffDays)[0];
            $payroll = $this->payrolls($month)[$employee->getId()] ?? null;
            $paid = array_sum(array_map(static fn (SalaryPayment $p) => $p->getAmount(), $this->payments($month, $employee)));
            $months[] = [
                'month' => $month, 'label' => self::label($month),
                'gross' => null === $slip ? null : (int) $slip['gross'], 'net' => null === $slip ? null : (int) $slip['net'],
                'employerCost' => null === $slip ? null : (int) $slip['employerCost'], 'unpaidDays' => null === $slip ? 0 : (int) $slip['unpaidDays'],
                'extrasTotal' => null === $slip ? 0 : (int) $slip['extrasTotal'],
                'confirmed' => null !== $payroll, 'salary' => $payroll?->getSalary(), 'paid' => $paid,
            ];
        }
        $requests = $this->em->getRepository(StaffRequest::class)->findBy(['employee' => $employee], ['createdAt' => 'DESC'], 30);
        $today = new \DateTimeImmutable('today');
        $year = array_filter($months, static fn (array $m) => str_starts_with($m['month'], substr($last, 0, 4)));

        return $this->json([
            'employee' => [
                'id' => $employee->getId(), 'name' => $employee->getName(), 'role' => $employee->getRole(), 'phone' => $employee->getPhone(),
                'active' => $employee->isActive(), 'weeklyHours' => $employee->getWeeklyHours(), 'monthlySalary' => $employee->getMonthlySalary(),
                'salaryBasis' => $employee->getSalaryBasis(), 'hiredOn' => $employee->getHiredOn()?->format('Y-m-d'),
                'cnssNumber' => $employee->getCnssNumber(), 'headOfFamily' => $employee->isHeadOfFamily(), 'children' => $employee->getChildren(),
                'category' => $employee->getCategory(), 'contractType' => $employee->getContractType(),
                'contractLabel' => Employee::CONTRACTS[$employee->getContractType()], 'contractEnd' => $employee->getContractEnd()?->format('Y-m-d'),
                'transportAllowance' => $employee->getTransportAllowance(), 'attendanceBonus' => $employee->getAttendanceBonus(),
                'trialEnd' => $employee->getTrialEnd()?->format('Y-m-d'), 'medicalDue' => $employee->getMedicalDue()?->format('Y-m-d'),
                'seniorityMonths' => null === $employee->getHiredOn() ? null : (int) $employee->getHiredOn()->diff($today)->y * 12 + $employee->getHiredOn()->diff($today)->m,
                'leftOn' => $employee->getLeftOn()?->format('Y-m-d'), 'exitReason' => $employee->getExitReason(),
                'exitReasonLabel' => null === $employee->getExitReason() ? null : Employee::EXIT_REASONS[$employee->getExitReason()] ?? null,
                // CDD : jusqu'à quand il peut encore durer, et s'il faut passer en CDI (4 ans au plus)
                'cddLimit' => self::cddLimit($employee, $employee->getContractType())?->format('Y-m-d'),
                'cdiRequired' => null !== ($limit = self::cddLimit($employee, $employee->getContractType())) && null !== $employee->getContractEnd() && $employee->getContractEnd()->modify('+1 month') > $limit,
            ],
            'contracts' => array_map(static fn ($k, $l) => ['value' => $k, 'label' => $l], array_keys(Employee::CONTRACTS), Employee::CONTRACTS),
            'salaryGrid' => $this->cafe()->getSalaryGrid(),
            'gridWarning' => $this->gridWarning($employee),
            'cddReasons' => array_map(static fn ($k, $r) => ['value' => $k, 'label' => $r['fr']], array_keys($open = array_diff_key(self::CDD_REASONS, array_flip(self::CDD_REASONS_WITHDRAWN))), $open),
            'contractEndsSoon' => null !== $employee->getContractEnd() && $employee->getContractEnd() <= $today->modify('+30 days'),
            'leaveBalance' => $staffDays->leaveBalance($employee, $today),
            'requests' => array_map(static fn (StaffRequest $r) => [
                'id' => $r->getId(), 'kind' => $r->getKind(), 'kindLabel' => StaffRequest::KINDS[$r->getKind()], 'status' => $r->getStatus(),
                'statusLabel' => StaffRequest::STATUSES[$r->getStatus()], 'startDate' => $r->getStartDate()?->format('Y-m-d'), 'endDate' => $r->getEndDate()?->format('Y-m-d'),
                'createdAt' => $r->getCreatedAt()->format(\DATE_ATOM),
            ], $requests),
            'months' => $months,
            'salaryChanges' => array_map(self::salaryChangeView(...), $this->em->getRepository(SalaryChange::class)->findBy(['employee' => $employee], ['effectiveMonth' => 'DESC'], 12)),
            'yearTotals' => [
                'year' => (int) substr($last, 0, 4),
                'gross' => array_sum(array_map(static fn (array $m) => $m['gross'] ?? 0, $year)),
                'net' => array_sum(array_map(static fn (array $m) => $m['net'] ?? 0, $year)),
                'employerCost' => array_sum(array_map(static fn (array $m) => $m['employerCost'] ?? 0, $year)),
                'paid' => array_sum(array_column($year, 'paid')),
            ],
            'smig' => TunisianPayroll::smig($last, $employee->getWeeklyHours(), $this->cafe()->getPayrollRates()),
            'employer' => $this->employerView(),
        ]);
    }

    /** Contrat et primes fixes : { category?, contractType, contractEnd?, transportAllowance, attendanceBonus } (montants en DT). */
    #[Route('/payroll/{employeeId}/details', methods: ['PUT'], requirements: ['employeeId' => '\d+'])]
    public function details(int $employeeId, Request $request): JsonResponse
    {
        $employee = $this->own(Employee::class, $employeeId);
        $in = Payload::fromRequest($request);
        self::checkCddLimit($employee, (string) $in->string('contractType', $employee->getContractType()), $in->date('contractEnd'));
        $category = $in->string('category', null, 80);
        $grid = $this->cafe()->gridCategory($category);
        // « Appliquer le barème » : les primes de la catégorie remplacent celles saisies
        $useGrid = null !== $grid && (bool) $in->bool('applyGrid', false);
        $employee->setHrDetails(
            $category,
            (string) $in->string('contractType', $employee->getContractType()),
            $in->date('contractEnd'),
            $useGrid ? $grid['transportAllowance'] : self::millimes($in, 'transportAllowance', $employee->getTransportAllowance()),
            $useGrid ? $grid['attendanceBonus'] : self::millimes($in, 'attendanceBonus', $employee->getAttendanceBonus()),
        );
        $employee->setFollowUp(
            $in->has('trialEnd') ? $in->date('trialEnd') : $employee->getTrialEnd(),
            $in->has('medicalDue') ? $in->date('medicalDue') : $employee->getMedicalDue(),
        );
        $this->em->flush();

        return $this->json(['ok' => true, 'warnings' => array_values(array_filter([$this->gridWarning($employee)]))]);
    }

    /** Éléments variables du mois : { month, overtimeHours, bonus (DT), bonusLabel? }. */
    #[Route('/payroll/{employeeId}/extras', methods: ['PUT'], requirements: ['employeeId' => '\d+'])]
    public function saveExtras(int $employeeId, Request $request): JsonResponse
    {
        $employee = $this->own(Employee::class, $employeeId);
        $in = Payload::fromRequest($request);
        $month = self::monthOf($in->string('month'));
        $this->assertOpen($month);
        $extra = $this->extra($employee, $month);
        if (null === $extra) {
            $this->em->persist($extra = new PayrollExtra($employee, $month));
        }
        $hours = $in->float('overtimeHours', 0.0) ?? 0.0;
        $extra->update((int) round($hours * 60), self::millimes($in, 'bonus', 0), $in->string('bonusLabel', null, 80));
        $this->run($month)->invalidate();
        $this->em->flush();

        return $this->json(self::extraView($extra));
    }

    /** Coordonnées employeur portées sur les bulletins : adresse, n° CNSS employeur, taux accident du travail (en %). */
    #[Route('/payroll/employer', methods: ['GET'])]
    public function employer(): JsonResponse
    {
        return $this->json($this->employerView());
    }

    #[Route('/payroll/employer', methods: ['PUT'])]
    public function saveEmployer(Request $request): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $rate = $in->float('workAccidentRate');
        $rate = null === $rate ? null : $rate / 100;
        if (null !== $rate && ($rate < 0 || $rate > 0.1)) {
            throw new BusinessRuleException(['Le taux accident du travail doit être entre 0 et 10 %.']);
        }
        $this->cafe()->setEmployerDetails($in->string('address', null, 200), $in->string('employerCnss', null, 30), $rate);
        if ($in->has('taxId')) {
            $this->cafe()->setTaxId($in->string('taxId', null, 40));
        }
        $this->em->flush();

        return $this->json($this->employerView());
    }

    /**
     * Départ du salarié, avant de l'enregistrer : ?leftOn=AAAA-MM-JJ&reason=&noticePay=&severancePay= (DT).
     * Sans montants : préavis et indemnité de licenciement proposés selon le motif (à faire valider par le comptable).
     */
    #[Route('/payroll/{employeeId}/departure', methods: ['GET'], requirements: ['employeeId' => '\d+'])]
    public function departurePreview(int $employeeId, Request $request, StaffDays $staffDays): JsonResponse
    {
        $employee = $this->own(Employee::class, $employeeId);

        return $this->json($this->departure($employee, Payload::fromArray($request->query->all()), $staffDays));
    }

    /**
     * Enregistrer le départ : { leftOn, reason, noticePay?, severancePay? } (DT). Le salarié quitte l'équipe ;
     * le net du bulletin de sortie devient le salaire du mois de départ.
     */
    #[Route('/payroll/{employeeId}/departure', methods: ['POST'], requirements: ['employeeId' => '\d+'])]
    public function recordDeparture(int $employeeId, Request $request, StaffDays $staffDays): JsonResponse
    {
        $employee = $this->own(Employee::class, $employeeId);
        $data = $this->departure($employee, Payload::fromRequest($request), $staffDays);
        $leftOn = new \DateTimeImmutable($data['leftOn']);
        $this->assertOpen($leftOn->format('Y-m'));
        $employee->recordDeparture($leftOn, $data['reason'], $data['noticePay'], $data['severance']);

        $month = $leftOn->format('Y-m');
        $net = (int) $data['slip']['net'];
        $payroll = $this->payrolls($month)[$employee->getId()] ?? null;
        if (null === $payroll) {
            $this->em->persist($payroll = new Payroll($employee, $month, $net));
        }
        $payroll->update($net, 'Solde de tout compte');
        $this->em->flush();

        return $this->json($data, Response::HTTP_CREATED);
    }

    /** Passer un CDD (ou un stage) en CDI : la fiche n'a plus de date de fin de contrat. */
    #[Route('/payroll/{employeeId}/to-cdi', methods: ['POST'], requirements: ['employeeId' => '\d+'])]
    public function toCdi(int $employeeId): JsonResponse
    {
        $employee = $this->own(Employee::class, $employeeId);
        if ('cdi' === $employee->getContractType()) {
            throw new BusinessRuleException([sprintf('%s est déjà en CDI.', $employee->getName())]);
        }
        $employee->setHrDetails($employee->getCategory(), 'cdi', null, $employee->getTransportAllowance(), $employee->getAttendanceBonus());
        $this->em->flush();

        return $this->json(['contractType' => 'cdi', 'contractLabel' => Employee::CONTRACTS['cdi']]);
    }

    /**
     * Un CDD dure au plus 4 ans, renouvellements compris, depuis l'embauche : au-delà, la loi le transforme en CDI
     * (Code du travail, art. 6-4 ; à vérifier avec votre juriste pour les cas particuliers).
     */
    private static function checkCddLimit(Employee $employee, string $type, ?\DateTimeImmutable $end, ?\DateTimeImmutable $start = null): void
    {
        $limit = self::cddLimit($employee, $type, $start);
        if (null === $limit || null === $end || $end <= $limit) {
            return;
        }
        throw new BusinessRuleException([sprintf('Un CDD ne peut pas dépasser 4 ans au total, renouvellements compris : %s, embauché(e) le %s, peut rester en CDD au plus jusqu\'au %s. Au-delà, la loi le transforme en CDI : passez %s en CDI.',
            $employee->getName(), self::firstDay($employee, $start)->format('d/m/Y'), $limit->format('d/m/Y'), $employee->getName())]);
    }

    private static function firstDay(Employee $employee, ?\DateTimeImmutable $start = null): ?\DateTimeImmutable
    {
        $hired = $employee->getHiredOn();

        return null === $hired ? $start : (null === $start ? $hired : min($hired, $start));
    }

    /** Dernier jour possible en CDD (4 ans après l'embauche), ou null s'il ne s'agit pas d'un CDD. */
    private static function cddLimit(Employee $employee, string $type, ?\DateTimeImmutable $start = null): ?\DateTimeImmutable
    {
        $first = 'cdd' === $type ? self::firstDay($employee, $start) : null;

        return $first?->modify('+4 years')->modify('-1 day');
    }

    /** Départ enregistré par erreur : le salarié revient dans l'équipe. */
    #[Route('/payroll/{employeeId}/departure', methods: ['DELETE'], requirements: ['employeeId' => '\d+'])]
    public function cancelDeparture(int $employeeId): JsonResponse
    {
        $employee = $this->own(Employee::class, $employeeId);
        if (null === $employee->getLeftOn()) {
            throw new BusinessRuleException([sprintf('%s n\'a pas de départ enregistré.', $employee->getName())]);
        }
        $this->assertOpen($employee->getLeftOn()->format('Y-m'));
        $employee->cancelDeparture();
        $this->em->flush();

        return $this->json(['active' => true]);
    }

    /** Reçu pour solde de tout compte à imprimer et à faire signer (HTML). */
    #[Route('/payroll/{employeeId}/departure/receipt', methods: ['GET'], requirements: ['employeeId' => '\d+'])]
    public function departureReceipt(int $employeeId, StaffDays $staffDays): Response
    {
        $employee = $this->own(Employee::class, $employeeId);
        if (null === $employee->getLeftOn()) {
            throw new BusinessRuleException([sprintf('Enregistrez d\'abord le départ de %s.', $employee->getName())]);
        }

        return $this->render('payroll/departure_receipt.html.twig', [
            'cafe' => $this->cafe(), 'employee' => $employee, 'd' => $this->departure($employee, Payload::fromArray([]), $staffDays),
            'contract' => Employee::CONTRACTS[$employee->getContractType()], 'today' => new \DateTimeImmutable('today'),
            'owner' => $this->getUser() instanceof \App\Entity\User ? $this->getUser()->getDisplayName() : '',
        ]);
    }

    /** Attestation de travail à imprimer (HTML). */
    #[Route('/payroll/{employeeId}/certificate', methods: ['GET'], requirements: ['employeeId' => '\d+'])]
    public function certificate(int $employeeId): Response
    {
        $employee = $this->own(Employee::class, $employeeId);

        return $this->render('payroll/certificate.html.twig', [
            'cafe' => $this->cafe(), 'employee' => $employee, 'contract' => Employee::CONTRACTS[$employee->getContractType()],
            'today' => new \DateTimeImmutable('today'), 'owner' => $this->getUser() instanceof \App\Entity\User ? $this->getUser()->getDisplayName() : '',
        ]);
    }

    /**
     * Prolonger un contrat à durée déterminée : { months } (par défaut la durée du contrat précédent).
     * La nouvelle fin part de l'ancienne fin (ou d'aujourd'hui si elle est déjà passée).
     */
    #[Route('/payroll/{employeeId}/extend', methods: ['POST'], requirements: ['employeeId' => '\d+'])]
    public function extend(int $employeeId, Request $request): JsonResponse
    {
        $employee = $this->own(Employee::class, $employeeId);
        $end = $employee->getContractEnd() ?? throw new BusinessRuleException([sprintf('Le contrat de %s n\'a pas de date de fin.', $employee->getName())]);
        $months = Payload::fromRequest($request)->positiveInt('months') ?? self::contractMonths($employee);
        if ($months > 60) {
            throw new BusinessRuleException(['Une prolongation dure au plus 60 mois.']);
        }
        $from = max($end, new \DateTimeImmutable('today'));
        $newEnd = $from->modify('+1 day')->modify("+$months months")->modify('-1 day');
        self::checkCddLimit($employee, $employee->getContractType(), $newEnd);
        $employee->setHrDetails($employee->getCategory(), $employee->getContractType(), $newEnd, $employee->getTransportAllowance(), $employee->getAttendanceBonus());
        $this->em->flush();

        return $this->json(['contractEnd' => $newEnd->format('Y-m-d'), 'months' => $months]);
    }

    /**
     * Lecture de la photo de la carte d'identité du salarié (recto, et verso si besoin) pour remplir
     * le formulaire du contrat. Les photos sont lues en mémoire puis oubliées : rien n'est enregistré.
     */
    #[Route('/payroll/{employeeId}/contract/id-card', methods: ['POST'], requirements: ['employeeId' => '\d+'])]
    public function readIdCard(int $employeeId, Request $request, DocumentReader $reader): JsonResponse
    {
        $this->own(Employee::class, $employeeId);
        // Données personnelles (loi 2004-63) : la photo part vers un service de lecture à l'étranger, seulement avec l'accord du salarié
        if ('1' !== $request->request->get('consent')) {
            throw new BusinessRuleException(['Demandez d\'abord l\'accord du salarié : la photo de sa carte est envoyée à un service de lecture situé hors de Tunisie. Sans accord, remplissez le formulaire à la main.']);
        }
        $files = array_values($request->files->all('pages'));
        if ([] === $files) {
            throw new BusinessRuleException([(int) $request->server->get('CONTENT_LENGTH', 0) > 1024
                ? 'Photo trop lourde : 15 Mo au plus. Reprenez-la en qualité normale.'
                : 'Prenez en photo la carte d\'identité (recto, puis verso si besoin).']);
        }
        if (\count($files) > 2) {
            throw new BusinessRuleException(['Deux photos au plus : le recto et le verso de la carte.']);
        }
        $images = [];
        foreach ($files as $n => $file) {
            if (!$file instanceof UploadedFile || !$file->isValid() || $file->getSize() > 15 * 1024 * 1024) {
                throw new BusinessRuleException([sprintf('La photo %d n\'a pas pu être reçue (15 Mo au plus).', $n + 1)]);
            }
            if (!\in_array($file->getMimeType(), ['image/jpeg', 'image/png', 'image/webp'], true)) {
                throw new BusinessRuleException([sprintf('Photo %d : format non accepté (JPEG, PNG ou WebP).', $n + 1)]);
            }
            $images[] = (string) file_get_contents($file->getPathname());
        }

        try {
            $reading = $reader->readIdCard($images);
        } catch (ReadingFailed $e) {
            throw new BusinessRuleException([str_starts_with($e->getMessage(), 'La lecture des photos') ? $e->getMessage() : 'La carte n\'a pas pu être lue pour le moment. Réessayez ou remplissez le formulaire à la main.']);
        }
        if (!$reading->readable) {
            throw new BusinessRuleException(['Cette photo ne ressemble pas à une carte d\'identité lisible. Reprenez-la bien à plat, sans reflet, la carte entière dans le cadre.']);
        }

        return $this->json($reading->toArray());
    }

    /**
     * Contrat de travail en arabe ou en français (selon l'écriture du nom du salarié, ou { language: ar | fr }), prêt à imprimer et à signer.
     * Les numéros de carte d'identité servent seulement au document : ils ne sont pas enregistrés.
     * Le type de contrat, les dates, l'horaire et le salaire sont reportés sur la fiche du salarié.
     */
    #[Route('/payroll/{employeeId}/contract', methods: ['POST'], requirements: ['employeeId' => '\d+'])]
    public function contract(int $employeeId, Request $request): Response
    {
        $employee = $this->own(Employee::class, $employeeId);
        $in = Payload::fromRequest($request);
        $type = 'cdi' === $in->string('contractType') ? 'cdi' : 'cdd';
        $start = $in->date('startDate') ?? throw new BusinessRuleException(['Indiquez la date de début du contrat.']);
        $end = 'cdd' === $type ? ($in->date('endDate') ?? throw new BusinessRuleException(['Indiquez la date de fin du contrat à durée déterminée.'])) : null;
        if (null !== $end && $end <= $start) {
            throw new BusinessRuleException(['La fin du contrat doit venir après son début.']);
        }
        self::checkCddLimit($employee, $type, $end, $start);
        $salary = (int) round(($in->float('salary') ?? 0) * 1000);
        if ($salary <= 0) {
            throw new BusinessRuleException(['Indiquez le salaire mensuel.']);
        }
        $hours = $in->positiveInt('weeklyHours') ?? 48;
        $errors = [];
        // Motif du CDD (Code du travail, art. 6-4) : obligatoire
        $reason = $in->string('cddReason', null, 20);
        if ('cdd' === $type && !isset(self::CDD_REASONS[(string) $reason])) {
            $errors[] = 'Choisissez le motif du CDD (surcroît de travail, remplacement, saison…) : la loi l\'exige.';
        } elseif ('cdd' === $type && \in_array($reason, self::CDD_REASONS_WITHDRAWN, true)) {
            $errors[] = 'Depuis la réforme du Code du travail de 2025, le CDD « d\'un commun accord » n\'est plus admis : choisissez un motif précis (surcroît de travail, remplacement, saison, travaux urgents) ou faites un CDI. Faites confirmer par un juriste.';
        }
        // Période d'essai : 6 mois au plus pour un employé (art. 18), et plus courte que le CDD
        $trial = $in->int('trialMonths', 0) ?? 0;
        if ($trial < 0 || $trial > 6) {
            $errors[] = 'Période d\'essai : 6 mois au plus pour un employé (Code du travail, art. 18).';
        } elseif (null !== $end && $trial > 0 && $start->modify("+$trial months") > $end) {
            $errors[] = 'La période d\'essai doit être plus courte que le contrat.';
        }
        if ($hours < 1 || $hours > 48) {
            $errors[] = 'Heures par semaine : 48 au plus.';
        }
        if (($in->positiveInt('restDays') ?? 1) < 1) {
            $errors[] = 'Au moins un jour de repos par semaine.';
        }
        // SMIG : le salaire brut ne peut pas être inférieur au minimum légal pour cet horaire
        TunisianPayroll::forMonth($start->format('Y-m'), $this->cafe()->getPayrollRates());
        $gross = 'gross' === $in->string('salaryBasis') ? $salary : TunisianPayroll::grossForNet($salary);
        $smig = TunisianPayroll::smig($start->format('Y-m'), $hours, $this->cafe()->getPayrollRates());
        if ($gross < $smig) {
            $errors[] = sprintf('Salaire sous le SMIG : %s DT brut pour %d h par semaine, le minimum est d\'environ %s DT brut. Augmentez le salaire (montant indicatif, à vérifier avec votre comptable).',
                Money::format($gross), $hours, Money::format($smig));
        }
        $category = $in->string('employeeCategory', null, 80) ?? $employee->getCategory();
        $grid = $this->cafe()->gridCategory($category);
        if (null !== $grid && $gross < $grid['minGross']) {
            $errors[] = sprintf('Salaire sous le barème de votre convention : catégorie %s, minimum %s DT brut.', $grid['code'], Money::format($grid['minGross']));
        }
        if ([] !== $errors) {
            throw new BusinessRuleException($errors);
        }
        if (null === $in->string('employerName', null, 120) || null === $in->string('employeeName', null, 120)) {
            throw new BusinessRuleException(['Indiquez le nom de l\'employeur et celui du salarié.']);
        }

        // La fiche du salarié suit le contrat signé : l'alerte de fin de contrat en dépend
        $employee->setHrDetails($category, $type, $end, $employee->getTransportAllowance(), $employee->getAttendanceBonus());
        $employee->setContract($employee->getMonthlySalary() ?? $salary, $employee->getHiredOn() ?? $start);

        // Le contrat est gardé dans le dossier du salarié, sans les données de carte d'identité
        $data = '' === $request->getContent() ? [] : (array) json_decode($request->getContent(), true);
        $data['signDate'] ??= (new \DateTimeImmutable('today'))->format('Y-m-d');
        $language = self::contractLanguage($in);
        // Le document d'abord : une date mal écrite arrête tout avant d'enregistrer
        $document = $this->contractDocument($in, $type, $start, $end, $salary, $hours, $trial, $reason, $category, $language);
        $this->em->persist(new EmploymentContract($employee, $type, $start, $end, $in->string('job', null, 80), $salary, $language, $data));
        $this->em->flush();

        return $document;
    }

    /**
     * Tous les contrats préparés dans Mhasbi, du plus récent au plus ancien ; ?employeeId= pour ceux d'un salarié.
     * Statut : en cours (dernier contrat, pas fini, salarié présent), terminé, ou remplacé par un contrat plus récent.
     */
    #[Route('/payroll/contracts', methods: ['GET'])]
    public function contracts(Request $request): JsonResponse
    {
        $criteria = ['cafe' => $this->cafe()];
        $only = Payload::fromArray($request->query->all())->positiveInt('employeeId');
        if (null !== $only) {
            $criteria['employee'] = $this->own(Employee::class, $only);
        }
        $all = $this->em->getRepository(EmploymentContract::class)->findBy($criteria, ['startDate' => 'DESC', 'id' => 'DESC']);
        $today = new \DateTimeImmutable('today');
        $latest = [];
        $rows = [];
        foreach ($all as $c) {
            $employee = $c->getEmployee();
            $isLatest = !isset($latest[$employee->getId()]);
            $latest[$employee->getId()] = true;
            $left = null !== $employee->getLeftOn() || !$employee->isActive();
            $status = match (true) {
                !$isLatest => 'replaced',
                $left || (null !== $c->getEndDate() && $c->getEndDate() < $today) => 'ended',
                $c->getStartDate() > $today => 'upcoming',
                default => 'current',
            };
            $rows[] = [
                'id' => $c->getId(), 'employeeId' => $employee->getId(), 'name' => $employee->getName(), 'left' => $left,
                'type' => $c->getType(), 'typeLabel' => Employee::CONTRACTS[$c->getType()] ?? $c->getType(),
                'startDate' => $c->getStartDate()->format('Y-m-d'), 'endDate' => $c->getEndDate()?->format('Y-m-d'),
                'job' => $c->getJob(), 'salary' => $c->getSalary(), 'language' => $c->getLanguage(),
                'createdAt' => $c->getCreatedAt()->format(\DATE_ATOM),
                'status' => $status,
                'statusLabel' => ['current' => 'En cours', 'upcoming' => 'À venir', 'ended' => 'Terminé', 'replaced' => 'Remplacé'][$status],
            ];
        }

        return $this->json(['contracts' => $rows]);
    }

    /** Réimpression d'un contrat gardé : mêmes clauses, lignes de carte d'identité à compléter à la main. */
    #[Route('/payroll/contracts/{id}/document', methods: ['GET'], requirements: ['id' => '\d+'])]
    public function contractCopy(int $id): Response
    {
        /** @var EmploymentContract $c */
        $c = $this->own(EmploymentContract::class, $id);
        $in = Payload::fromArray($c->getData());
        $reason = $in->string('cddReason', null, 20);

        return $this->contractDocument($in, $c->getType(), $c->getStartDate(), $c->getEndDate(), $c->getSalary(), $in->positiveInt('weeklyHours') ?? 48,
            $in->int('trialMonths', 0) ?? 0, isset(self::CDD_REASONS[(string) $reason]) ? $reason : null,
            $in->string('employeeCategory', null, 80) ?? $c->getEmployee()->getCategory(), $c->getLanguage());
    }

    /** Langue du contrat : celle de l'écriture du nom du salarié (arabe ou français), sauf choix contraire */
    private static function contractLanguage(Payload $in): string
    {
        $language = $in->string('language', null, 2);
        if ('fr' === $language || 'ar' === $language) {
            return $language;
        }

        return FrenchWords::isArabic((string) $in->string('employeeName', null, 120)) ? 'ar' : 'fr';
    }

    /** Document du contrat, prêt à imprimer et à signer, à partir des champs du formulaire. */
    private function contractDocument(Payload $in, string $type, \DateTimeImmutable $start, ?\DateTimeImmutable $end, int $salary, int $hours, int $trial, ?string $reason, ?string $category, string $language): Response
    {
        $person = static fn (string $prefix) => [
            'name' => $in->string($prefix.'Name', null, 120), 'cin' => $in->string($prefix.'Cin', null, 20),
            'cinDate' => self::pastDate($in, $prefix.'CinDate'), 'cinPlace' => $in->string($prefix.'CinPlace', null, 60),
            'address' => $in->string($prefix.'Address', null, 200), 'birthDate' => self::pastDate($in, $prefix.'BirthDate'),
            'nationality' => $in->string($prefix.'Nationality', null, 40),
        ];
        $employer = $person('employer');
        $worker = $person('employee');
        $months = null === $end ? null : (int) $start->diff($end->modify('+1 day'))->y * 12 + $start->diff($end->modify('+1 day'))->m;
        $fr = 'fr' === $language;
        $words = $fr ? FrenchWords::class : ArabicWords::class;
        return $this->render($fr ? 'payroll/contract_fr.html.twig' : 'payroll/contract.html.twig', [
            'type' => $type, 'start' => $start, 'end' => $end, 'months' => $months,
            'startText' => $words::date($start), 'endText' => null === $end ? null : $words::date($end),
            'monthsText' => null === $months ? null : $words::number($months),
            'renewable' => (bool) $in->bool('renewable', true),
            'employer' => $employer, 'worker' => $worker,
            'representative' => $person('representative'),
            'cafe' => [
                'name' => $in->string('cafeName', $this->cafe()->getName(), 120), 'category' => $in->string('cafeCategory', null, 60),
                'address' => $in->string('cafeAddress', $this->cafe()->getAddress(), 200),
            ],
            'job' => $in->string('job', null, 80) ?? ($fr ? 'employé' : 'عامل'), 'duties' => $in->string('duties', null, 600),
            'hours' => $hours, 'hoursText' => $words::number($hours),
            'salary' => $salary, 'salaryText' => $words::money($salary), 'salaryAmount' => number_format($salary / 1000, 3, $fr ? ',' : '،', $fr ? ' ' : ''),
            'salaryBasis' => 'gross' === $in->string('salaryBasis') ? ($fr ? 'brut' : 'خام') : ($fr ? 'net' : 'صافية'),
            'grid' => $in->string('salaryGrid', null, 300),
            'restDays' => $in->positiveInt('restDays') ?? 1,
            'notice' => $in->positiveInt('noticeDays') ?? 3,
            'trialMonths' => $trial,
            'cddReason' => 'cdd' === $type ? (self::CDD_REASONS[(string) $reason][$fr ? 'fr' : 'ar'] ?? null) : null,
            'category' => $category,
            'court' => $in->string('court', null, 60) ?? ($fr ? 'Tunis' : 'تونس'),
            'place' => $in->string('signPlace', null, 60) ?? ($fr ? 'Tunis' : 'تونس'),
            'signDate' => $words::date($in->date('signDate') ?? new \DateTimeImmutable('today')),
            'signDateShort' => ($in->date('signDate') ?? new \DateTimeImmutable('today'))->format('d/m/Y'),
        ]);
    }

    /** Date passée, ancienne possible (naissance, carte d'identité) : AAAA-MM-JJ entre 1900 et aujourd'hui. */
    private static function pastDate(Payload $in, string $key): ?\DateTimeImmutable
    {
        $value = $in->string($key, null, 10);
        if (null === $value || '' === $value) {
            return null;
        }
        $date = 1 === preg_match('/^\d{4}-\d{2}-\d{2}$/D', $value) ? \DateTimeImmutable::createFromFormat('!Y-m-d', $value) : false;
        if (false === $date || $date->format('Y-m-d') !== $value || (int) $date->format('Y') < 1900 || $date > new \DateTimeImmutable('today')) {
            throw new BusinessRuleException([sprintf('Champ « %s » : date passée au format AAAA-MM-JJ attendue.', $key)]);
        }

        return $date;
    }

    /** Durée en mois du contrat en cours (embauche → fin), 3 mois si on ne sait pas. */
    private static function contractMonths(Employee $employee): int
    {
        $hired = $employee->getHiredOn();
        $end = $employee->getContractEnd();
        if (null === $hired || null === $end || $end <= $hired) {
            return 3;
        }
        $d = $hired->diff($end->modify('+1 day'));
        $months = $d->y * 12 + $d->m;

        return max(1, min(24, $months));
    }

    // ---

    /**
     * Solde de tout compte d'un salarié : bulletin du mois de départ (jours travaillés, congés non pris, préavis,
     * indemnité de licenciement), ce qui a déjà été versé ce mois-là et le reste à payer.
     * Les valeurs absentes de $in reprennent le départ enregistré, puis les propositions.
     *
     * @return array<string, mixed>
     */
    private function departure(Employee $employee, Payload $in, StaffDays $staffDays): array
    {
        if (null === $employee->getMonthlySalary()) {
            throw new BusinessRuleException([sprintf('Renseignez d\'abord le salaire mensuel de %s dans sa fiche (Équipe).', $employee->getName())]);
        }
        $leftOn = $in->has('leftOn') ? $in->date('leftOn') : $employee->getLeftOn();
        if (null === $leftOn) {
            throw new BusinessRuleException(['Indiquez le dernier jour travaillé.']);
        }
        if (null !== $employee->getHiredOn() && $leftOn < $employee->getHiredOn()) {
            throw new BusinessRuleException([sprintf('Le dernier jour travaillé ne peut pas être avant l\'embauche (%s).', $employee->getHiredOn()->format('d/m/Y'))]);
        }
        if ($leftOn > new \DateTimeImmutable('today +3 months')) {
            throw new BusinessRuleException(['Le départ s\'enregistre au plus 3 mois à l\'avance.']);
        }
        $reason = (string) ($in->string('reason', null, 20) ?? $employee->getExitReason() ?? 'resignation');
        if (!isset(Employee::EXIT_REASONS[$reason])) {
            throw new BusinessRuleException(['Motif du départ inconnu.']);
        }
        $month = $leftOn->format('Y-m');
        $seniority = null === $employee->getHiredOn() ? 0 : (int) $employee->getHiredOn()->diff($leftOn->modify('+1 day'))->y * 12 + $employee->getHiredOn()->diff($leftOn->modify('+1 day'))->m;

        // Propositions : licenciement d'un CDI → un mois de préavis payé et l'indemnité légale (à faire valider)
        [$base] = $this->computeSlip($employee, $month, $staffDays, ['leftOn' => $leftOn, 'noticePay' => 0, 'severance' => 0]);
        $dismissedCdi = 'dismissal' === $reason && 'cdi' === $employee->getContractType();
        $suggestedNotice = $dismissedCdi ? (int) $base['baseGross'] : 0;
        $suggestedSeverance = $dismissedCdi ? TunisianPayroll::suggestedSeverance((int) $base['baseGross'], $seniority) : 0;
        $sameAsSaved = null !== $employee->getLeftOn() && !$in->has('reason') && !$in->has('leftOn');
        $notice = self::millimes($in, 'noticePay', $sameAsSaved ? $employee->getExitNoticePay() : $suggestedNotice);
        $severance = self::millimes($in, 'severancePay', $sameAsSaved ? $employee->getExitSeverance() : $suggestedSeverance);

        [$slip, $days] = $this->computeSlip($employee, $month, $staffDays, ['leftOn' => $leftOn, 'noticePay' => $notice, 'severance' => $severance]);
        // Déjà versé pour ce mois, et parts d'avance étalée prévues après le départ : plus aucun salaire ne les retirera
        $paid = $laterAdvances = 0;
        foreach ($this->em->getRepository(SalaryPayment::class)->findBy(['employee' => $employee]) as $p) {
            if ($p->getMonth() === $month) {
                $paid += $p->getAmount();
            } elseif ($p->getMonth() > $month) {
                $laterAdvances += $p->getAmount();
            }
        }
        $remaining = (int) $slip['net'] - $paid - $laterAdvances;

        return [
            'employee' => ['id' => $employee->getId(), 'name' => $employee->getName(), 'hiredOn' => $employee->getHiredOn()?->format('Y-m-d'),
                'contractType' => $employee->getContractType(), 'contractLabel' => Employee::CONTRACTS[$employee->getContractType()]],
            'recorded' => null !== $employee->getLeftOn(),
            'leftOn' => $leftOn->format('Y-m-d'),
            'month' => $month,
            'monthLabel' => self::label($month),
            'reason' => $reason,
            'reasonLabel' => Employee::EXIT_REASONS[$reason],
            'reasons' => array_map(static fn ($k, $l) => ['value' => $k, 'label' => $l], array_keys(Employee::EXIT_REASONS), Employee::EXIT_REASONS),
            'seniorityMonths' => $seniority,
            'workedDays' => $days['exit']['workedDays'],
            'workedPay' => (int) $slip['baseGross'] - (int) $slip['unpaidDeduction'] - (int) $slip['outsideDeduction'],
            'outsideDays' => $days['exit']['outsideDays'],
            'leaveDays' => $days['exit']['leaveDays'],
            'leavePay' => $days['exit']['leavePay'],
            'noticePay' => $notice,
            'severance' => $severance,
            'suggestions' => ['noticePay' => $suggestedNotice, 'severance' => $suggestedSeverance],
            'slip' => ['gross' => (int) $slip['gross'], 'cnss' => (int) $slip['cnss'], 'irpp' => (int) $slip['irpp'], 'css' => (int) $slip['css'],
                'net' => (int) $slip['net'], 'employerCost' => (int) $slip['employerCost']],
            'lines' => TunisianPayroll::lines($slip),
            'paid' => $paid,
            'laterAdvances' => $laterAdvances,
            'remaining' => $remaining,
            'notes' => array_values(array_filter([
                $remaining < 0 ? sprintf('Les avances dépassent le net à payer : %s doit encore %s. Convenez par écrit du remboursement.', $employee->getName(), Money::format(-$remaining)) : null,
                $dismissedCdi ? 'Licenciement : préavis d\'un mois payé et indemnité d\'un jour de salaire par mois de présence (au plus 3 mois) proposés. Vérifiez avec votre comptable : la convention collective peut prévoir davantage, et une faute grave les supprime.' : null,
                'trial' === $reason ? 'Fin de la période d\'essai : ni préavis ni indemnité de licenciement en principe.' : null,
                'end_cdd' === $reason ? 'Fin de CDD à la date prévue : ni préavis ni indemnité de licenciement en principe.' : null,
                'Congés non pris : solde de l\'année en cours, payé au salaire journalier (brut ÷ 26).',
                'Calcul indicatif : à faire valider par votre comptable avant de payer et de faire signer le reçu.',
            ])),
        ];
    }

    private function extra(Employee $employee, string $month): ?PayrollExtra
    {
        return $this->em->getRepository(PayrollExtra::class)->findOneBy(['employee' => $employee, 'month' => $month]);
    }

    private static function extraView(?PayrollExtra $e): array
    {
        return [
            'overtimeMinutes' => $e?->getOvertimeMinutes() ?? 0,
            'bonus' => $e?->getBonus() ?? 0,
            'bonusLabel' => $e?->getBonusLabel(),
        ];
    }

    /**
     * « Mon équipe » pour le gérant : poste, contrat, fin de contrat, congés et demandes de chaque salarié, sans aucun salaire.
     */
    #[Route('/team-hr', methods: ['GET'])]
    public function teamHr(StaffDays $staffDays): JsonResponse
    {
        $today = new \DateTimeImmutable('today');
        $people = [];
        foreach ($this->em->getRepository(Employee::class)->findBy(['cafe' => $this->cafe(), 'active' => true], ['name' => 'ASC']) as $employee) {
            $end = $employee->getContractEnd();
            $people[] = [
                'id' => $employee->getId(), 'name' => $employee->getName(), 'role' => $employee->getRole(), 'phone' => $employee->getPhone(),
                'category' => $employee->getCategory(), 'weeklyHours' => $employee->getWeeklyHours(),
                'contractType' => $employee->getContractType(), 'contractLabel' => Employee::CONTRACTS[$employee->getContractType()],
                'hiredOn' => $employee->getHiredOn()?->format('Y-m-d'), 'contractEnd' => $end?->format('Y-m-d'),
                'daysLeft' => null === $end ? null : (int) $today->diff($end)->format('%r%a'),
                'endsSoon' => null !== $end && $end <= $today->modify('+30 days'),
                'leave' => $staffDays->leaveBalance($employee, $today),
                'pendingRequests' => \count($this->em->getRepository(StaffRequest::class)->findBy(['employee' => $employee, 'status' => StaffRequest::PENDING])),
            ];
        }

        return $this->json(['employees' => $people]);
    }

    /** Payé chaque semaine : les semaines du mois, ce qui est gagné et ce qui reste à verser. ?month=AAAA-MM */
    #[Route('/payroll/{employeeId}/weeks', methods: ['GET'], requirements: ['employeeId' => '\d+'])]
    public function weeks(int $employeeId, Request $request, \App\Service\Payroll\SalaryPayments $salaryPayments): JsonResponse
    {
        $employee = $this->own(Employee::class, $employeeId);
        $month = self::monthOf($request->query->getString('month', (new \DateTimeImmutable('today'))->format('Y-m')));

        return $this->json(['month' => $month, 'payFrequency' => $employee->getPayFrequency(), 'weeks' => $salaryPayments->weeks($employee, $month)]);
    }

    /** Barème de la convention collective, tel que saisi par le propriétaire (montants en millimes). */
    #[Route('/payroll/salary-grid', methods: ['GET'])]
    public function salaryGrid(): JsonResponse
    {
        return $this->json(['grid' => $this->cafe()->getSalaryGrid()]);
    }

    /** Enregistrer le barème : { grid: [{ code, label, minGross, transportAllowance?, attendanceBonus? }] } (montants en DT). */
    #[Route('/payroll/salary-grid', methods: ['PUT'])]
    public function saveSalaryGrid(Request $request): JsonResponse
    {
        $rows = $request->toArray()['grid'] ?? [];
        if (!\is_array($rows) || \count($rows) > 40) {
            throw new BusinessRuleException(['Le barème compte 40 catégories au plus.']);
        }
        $grid = [];
        $errors = [];
        $amount = static fn (mixed $v): int => is_numeric(str_replace([',', ' '], ['.', ''], (string) $v)) ? (int) round((float) str_replace([',', ' '], ['.', ''], (string) $v) * 1000) : -1;
        foreach (array_values($rows) as $i => $row) {
            $code = \is_array($row) ? trim((string) ($row['code'] ?? '')) : '';
            if ('' === $code) {
                continue;
            }
            $line = [
                'code' => mb_substr($code, 0, 20),
                'label' => mb_substr(trim((string) ($row['label'] ?? '')), 0, 80),
                'minGross' => $amount($row['minGross'] ?? null),
                'transportAllowance' => $amount($row['transportAllowance'] ?? 0),
                'attendanceBonus' => $amount($row['attendanceBonus'] ?? 0),
            ];
            if ($line['minGross'] <= 0 || $line['transportAllowance'] < 0 || $line['attendanceBonus'] < 0) {
                $errors[] = sprintf('Catégorie %s : indiquez le salaire minimum brut et des primes positives.', $code);
            }
            foreach ($grid as $other) {
                if (mb_strtolower($other['code']) === mb_strtolower($line['code'])) {
                    $errors[] = sprintf('La catégorie %s est écrite deux fois.', $code);
                }
            }
            $grid[] = $line;
        }
        if ([] !== $errors) {
            throw new BusinessRuleException($errors);
        }
        usort($grid, static fn ($a, $b) => strnatcmp($a['code'], $b['code']));
        $this->cafe()->setSalaryGrid($grid);
        $this->em->flush();

        return $this->json(['grid' => $this->cafe()->getSalaryGrid()]);
    }

    /** Salaire brut du contrat sous le minimum de sa catégorie dans le barème saisi ? */
    private function gridWarning(Employee $employee, ?int $gross = null): ?string
    {
        $grid = $this->cafe()->gridCategory($employee->getCategory());
        $salary = $employee->getMonthlySalary();
        if (null === $grid || (null === $gross && null === $salary)) {
            return null;
        }
        if (null === $gross) {
            TunisianPayroll::forMonth(null, $this->cafe()->getPayrollRates());
        }
        $gross ??= 'gross' === $employee->getSalaryBasis() ? $salary : TunisianPayroll::grossForNet($salary, $employee->isHeadOfFamily(), $employee->getChildren(), self::regime($employee));

        return $gross < $grid['minGross']
            ? sprintf('Salaire sous le barème de la convention : catégorie %s%s, minimum %s DT brut, contrat à %s DT brut.',
                $grid['code'], '' !== $grid['label'] ? ' ('.$grid['label'].')' : '', Money::format($grid['minGross']), Money::format($gross))
            : null;
    }

    /** @param list<string> $months taux CNSS du trimestre, mois par mois s'ils changent en cours de route */
    private function cnssRatesNote(array $months): string
    {
        $byMonth = [];
        foreach ($months as $month) {
            $r = TunisianPayroll::ratesFor($month, $this->cafe()->getPayrollRates());
            $byMonth[$month] = sprintf('%s salarié, %s employeur', PayrollRates::percent($r['cnssEmployee']), PayrollRates::percent($r['cnssEmployer']));
        }

        return 'Taux : '.(1 === \count(array_unique($byMonth)) ? reset($byMonth)
            : implode(' ; ', array_map(static fn (string $m, string $t) => self::label($m).' : '.$t, array_keys($byMonth), $byMonth))).' (à vérifier).';
    }

    private function employerView(): array
    {
        $cafe = $this->cafe();

        return [
            'name' => $cafe->getName(), 'address' => $cafe->getAddress(), 'taxId' => $cafe->getTaxId(), 'employerCnss' => $cafe->getEmployerCnss(),
            'workAccidentRate' => null === $cafe->getWorkAccidentRate() ? null : round($cafe->getWorkAccidentRate() * 100, 3),
            'defaultWorkAccidentRate' => TunisianPayroll::WORK_ACCIDENT * 100,
        ];
    }

    /** Montant saisi en dinars (« 36,112 ») → millimes. */
    private static function millimes(Payload $in, string $key, int $default): int
    {
        if (!$in->has($key)) {
            return $default;
        }
        $v = $in->float($key);

        return null === $v ? 0 : max(0, (int) round($v * 1000));
    }

    /**
     * Bulletin d'un salarié pour un mois (le salaire convenu doit être connu).
     *
     * @return array{0: array<string, int|float>, 1: array<string, mixed>}
     */
    /**
     * @param array{leftOn: \DateTimeImmutable, noticePay: int, severance: int}|null $departure départ à simuler (sinon celui enregistré)
     */
    private function computeSlip(Employee $employee, string $month, StaffDays $staffDays, ?array $departure = null, ?int $salary = null): array
    {
        $contract = $salary ?? (int) $employee->getMonthlySalary();
        $days = $staffDays->month($employee, $month);
        $unpaid = $days['unpaid'] + $days['sick'] + $days['absences'];
        // Payé à la journée : le salaire du mois est le prix de la journée × les jours travaillés au planning
        // (et les congés payés), sans retenue en plus pour les jours non travaillés
        $byDay = null;
        if ($employee->isPaidByDay()) {
            $byDay = $days['worked'] + $days['leave'];
            $contract = (int) $employee->getDailyRate() * $byDay;
            $unpaid = 0;
        }
        $at = $this->cafe()->getWorkAccidentRate();
        [$hof, $children] = [$employee->isHeadOfFamily(), $employee->getChildren()];

        // Mois du départ : seuls les jours travaillés jusqu'au dernier jour sont payés
        $departure ??= null === $employee->getLeftOn() ? null
            : ['leftOn' => $employee->getLeftOn(), 'noticePay' => $employee->getExitNoticePay(), 'severance' => $employee->getExitSeverance()];
        $exit = null !== $departure && $departure['leftOn']->format('Y-m') === $month ? $departure : null;
        // Mois d'embauche : les jours avant l'arrivée ne sont pas payés (sauf payé à la journée, déjà compté au planning)
        $hiredOn = $employee->getHiredOn();
        $hire = null === $byDay && null !== $hiredOn && $hiredOn->format('Y-m') === $month && '01' !== $hiredOn->format('d') ? $hiredOn : null;
        $outside = 0;
        if (null !== $exit || null !== $hire) {
            $worked = TunisianPayroll::workingDays($hire ?? new \DateTimeImmutable($month.'-01'), $exit['leftOn'] ?? (new \DateTimeImmutable($month.'-01'))->modify('last day of this month'), $month, $employee->getRestDays(), false);
            $outside = max(0, TunisianPayroll::WORKING_DAYS - $worked);
        }
        $regime = self::regime($employee);
        // Taux du mois du bulletin (barème daté)
        TunisianPayroll::forMonth($month, $this->cafe()->getPayrollRates());
        $slip = 'gross' === $employee->getSalaryBasis()
            ? TunisianPayroll::fromGross($contract, $unpaid, $hof, $children, $at, $outside, $regime)
            : TunisianPayroll::fromNet($contract, $unpaid, $hof, $children, $at, $outside, $regime);

        // Éléments variables : indemnité de transport (au prorata des jours payés), prime de présence
        // (perdue en cas d'absence non justifiée), heures supplémentaires et prime exceptionnelle du mois
        $paidDays = $byDay ?? TunisianPayroll::WORKING_DAYS - (int) $slip['unpaidDays'] - (int) $slip['outsideDays'];
        // Prix brut d'une journée : payé à la journée, le brut du mois ÷ les jours payés
        $dayGross = null === $byDay ? (int) $slip['dayRate'] : (int) round((int) $slip['baseGross'] / max(1, $byDay));
        $extra = $this->extra($employee, $month);
        $weekly = min(48, $employee->getWeeklyHours() ?: 48);
        $hourly = null === $byDay ? (int) $slip['baseGross'] / ($weekly * 52 / 12) : $dayGross / ($weekly / 6);
        $minutes = $extra?->getOvertimeMinutes() ?? 0;
        // Heures supplémentaires : régime 48 h, majorées de 75 % ; contrat de moins de 48 h, les heures jusqu'à 48 h
        // par semaine sont majorées de 25 % et celles au-delà de 48 h de 75 % (ramené au mois : 52 semaines / 12)
        // Seuils appliqués semaine par semaine d'après le planning et le pointage ; les heures notées à la main
        // se répartissent comme celles du planning (à défaut de planning : règle ramenée au mois)
        [$week25, $week75] = $this->overtimeWeeks($employee, $month);
        if ($week25 + $week75 > 0) {
            $at25 = $minutes === $week25 + $week75 ? $week25 : (int) round($minutes * $week25 / ($week25 + $week75));
        } else {
            $at25 = $weekly >= 48 ? 0 : min($minutes, (int) round((48 - $weekly) * 60 * 52 / 12));
        }
        $at75 = $minutes - $at25;
        $overtime = static fn (string $code, int $min, float $rate) => ['code' => $code, 'label' => sprintf('Heures supplémentaires (majorées de %d %%)', (int) round(($rate - 1) * 100)),
            'amount' => (int) round($hourly * $rate * $min / 60), 'base' => $min, 'unit' => 'minutes', 'rate' => Money::format((int) round($hourly * $rate)).' / h'];
        // Jours fériés travaillés : payés en plus (le salaire du mois couvre déjà le jour férié chômé)
        $holidayDates = $this->holidaysWorked($employee, $month);
        $extras = [
            ['code' => 'transport', 'label' => 'Indemnité de transport', 'amount' => (int) round($employee->getTransportAllowance() * $paidDays / TunisianPayroll::WORKING_DAYS),
                'base' => $paidDays, 'unit' => 'days'],
            ['code' => 'presence', 'label' => 'Prime de présence', 'amount' => $days['absences'] > 0 ? 0 : $employee->getAttendanceBonus()],
            $at25 > 0 ? $overtime('overtime', $at25, 1.25) : $overtime('overtime', $at75, 1.75),
            ...($at25 > 0 && $at75 > 0 ? [$overtime('overtime_75', $at75, 1.75)] : []),
            ['code' => 'holiday', 'label' => 'Jours fériés travaillés (payés en plus)', 'amount' => $dayGross * \count($holidayDates),
                'base' => \count($holidayDates), 'unit' => 'days', 'rate' => Money::format($dayGross).' / j'],
            ['code' => 'bonus', 'label' => $extra?->getBonusLabel() ?? 'Prime exceptionnelle', 'amount' => $extra?->getBonus() ?? 0],
            // Pourboires collectés et reversés par l'employeur sur la paie : élément du salaire, soumis à la CNSS et à l'impôt
            ['code' => 'tips', 'label' => 'Pourboires reversés par l\'employeur', 'amount' => (new \App\Service\Hr\Tips($this->em))->forPayslip($employee, $month)],
        ];
        $days['paidByDay'] = null === $byDay ? null : ['rate' => $employee->getDailyRate(), 'worked' => $days['worked'], 'leave' => $days['leave'], 'paid' => $byDay];
        $days['exit'] = null;
        $days['hiredOn'] = $hire?->format('Y-m-d');
        if (null !== $exit) {
            // Solde de tout compte : congés acquis non pris et préavis payé, soumis aux cotisations et à l'impôt
            // Congés acquis jusqu'au départ : le mois de départ compte s'il a été travaillé au moins jusqu'au 15
            $upTo = (int) $exit['leftOn']->format('j') >= 15 ? $exit['leftOn']->modify('last day of this month') : $exit['leftOn'];
            $leaveDays = max(0, $staffDays->leaveBalance($employee, $upTo)['remaining']);
            $leavePay = (int) round((int) $slip['baseGross'] * $leaveDays / TunisianPayroll::WORKING_DAYS);
            $extras[] = ['code' => 'leave_pay', 'label' => 'Indemnité compensatrice de congés non pris', 'amount' => $leavePay, 'base' => $leaveDays, 'unit' => 'days',
                'rate' => Money::format((int) $slip['dayRate']).' / j'];
            $extras[] = ['code' => 'notice', 'label' => 'Indemnité compensatrice de préavis', 'amount' => $exit['noticePay']];
            $days['exit'] = ['leftOn' => $exit['leftOn']->format('Y-m-d'), 'workedDays' => $paidDays + (int) $slip['unpaidDays'], 'outsideDays' => (int) $slip['outsideDays'],
                'leaveDays' => $leaveDays, 'leavePay' => $leavePay, 'noticePay' => $exit['noticePay'], 'severance' => $exit['severance']];
        }
        $slip = TunisianPayroll::withExtras($slip, $extras, $hof, $children, $at);
        if (null !== $exit && $exit['severance'] > 0) {
            $slip = TunisianPayroll::withSeverance($slip, $exit['severance']);
        }
        $days['presenceLost'] = $days['absences'] > 0 && $employee->getAttendanceBonus() > 0;
        $days['holidaysWorked'] = $holidayDates;
        $days['holidays'] = TunisianHolidays::between(new \DateTimeImmutable($month.'-01'), (new \DateTimeImmutable($month.'-01'))->modify('last day of this month'));

        return [$slip, $days];
    }

    /**
     * Minutes au-delà de l'horaire du contrat (48 h sans horaire), semaine par semaine (lundi à dimanche),
     * pour les services du mois au planning où la personne n'est pas notée absente.
     */
    private function overtimeFromPlanning(Employee $employee, string $month): int
    {
        return array_sum($this->overtimeWeeks($employee, $month));
    }

    /**
     * Heures en plus, semaine par semaine : [minutes majorées de 25 %, minutes majorées de 75 %].
     * La semaine compte en entier (lundi à dimanche), même quand elle commence le mois d'avant,
     * et ses heures sont rattachées au mois où elle finit. Le pointage remplace les heures prévues quand il existe.
     *
     * @return array{0: int, 1: int}
     */
    private function overtimeWeeks(Employee $employee, string $month): array
    {
        $first = new \DateTimeImmutable($month.'-01');
        $from = $first->modify('monday this week');
        $last = $first->modify('last day of this month');
        $to = 7 === (int) $last->format('N') ? $last : $last->modify('last sunday');
        $shifts = $this->em->createQueryBuilder()->select('s')->from(Shift::class, 's')
            ->where('s.employee = :e AND s.date >= :a AND s.date <= :b')
            ->setParameter('e', $employee)->setParameter('a', $from)->setParameter('b', $to)
            ->getQuery()->getResult();
        $weeks = [];
        foreach ($shifts as $shift) {
            if ('absent' !== $shift->getAttendance()) {
                $week = $shift->getDate()->format('o-W');
                $weeks[$week] = ($weeks[$week] ?? 0) + $shift->workedMinutes();
            }
        }
        $contract = min(48, $employee->getWeeklyHours() ?: 48) * 60;
        [$at25, $at75] = [0, 0];
        foreach ($weeks as $minutes) {
            // Contrat de moins de 48 h : jusqu'à 48 h dans la semaine à 25 %, au-delà à 75 %
            $at25 += max(0, min($minutes, 48 * 60) - $contract);
            $at75 += max(0, $minutes - 48 * 60);
        }

        return [$at25, $at75];
    }

    /** Régime de paie selon le contrat : SIVP et Karama ont leurs propres règles. */
    private static function regime(Employee $employee): string
    {
        return match ($employee->getContractType()) {
            'sivp' => TunisianPayroll::REGIME_SIVP,
            'karama' => TunisianPayroll::REGIME_KARAMA,
            default => TunisianPayroll::REGIME_GENERAL,
        };
    }

    /** @return list<string> jours fériés du mois où le salarié a un service au planning (sans absence notée) */
    private function holidaysWorked(Employee $employee, string $month): array
    {
        $start = new \DateTimeImmutable($month.'-01');
        $holidays = TunisianHolidays::between($start, $start->modify('last day of this month'));
        if ([] === $holidays) {
            return [];
        }
        $dates = [];
        $shifts = $this->em->createQueryBuilder()->select('s')->from(Shift::class, 's')
            ->where('s.employee = :e AND s.date >= :a AND s.date < :b')
            ->setParameter('e', $employee)->setParameter('a', $start)->setParameter('b', $start->modify('+1 month'))
            ->getQuery()->getResult();
        foreach ($shifts as $shift) {
            $d = $shift->getDate()->format('Y-m-d');
            if (isset($holidays[$d]) && 'absent' !== $shift->getAttendance()) {
                $dates[$d] = $d;
            }
        }
        sort($dates);

        return array_values($dates);
    }

    /** @param list<SalaryPayment> $payments */
    private function row(Employee $employee, string $month, ?Payroll $payroll, array $payments, int $minutes): array
    {
        $net = null === $payroll ? $this->bulletinNet($employee, $month) : null;
        $salary = $payroll?->getSalary() ?? $net ?? $employee->getMonthlySalary();
        // Pourboires reversés sur la paie : dans le brut du bulletin (donc dans le net) ;
        // ajoutés à part seulement quand le bulletin ne peut pas être calculé
        $tips = (new \App\Service\Hr\Tips($this->em))->forPayslip($employee, $month);
        $tipsApart = null === $payroll && null === $net ? $tips : 0;
        $advances = array_sum(array_map(static fn (SalaryPayment $p) => SalaryPayment::ADVANCE === $p->getKind() ? $p->getAmount() : 0, $payments));
        $paid = array_sum(array_map(static fn (SalaryPayment $p) => $p->getAmount(), $payments));

        return [
            'employeeId' => $employee->getId(),
            'name' => $employee->getName(),
            'role' => $employee->getRole(),
            'active' => $employee->isActive(),
            'monthlySalary' => $employee->getMonthlySalary(),
            'contractType' => $employee->getContractType(),
            'contractLabel' => Employee::CONTRACTS[$employee->getContractType()],
            'contractEnd' => $employee->getContractEnd()?->format('Y-m-d'),
            'salary' => $salary,
            'confirmed' => null !== $payroll,
            'note' => $payroll?->getNote(),
            'advances' => $advances,
            'paid' => $paid,
            'tips' => $tips,
            'remaining' => null === $salary ? null : $salary + $tipsApart - $paid,
            'plannedMinutes' => $minutes,
            'absences' => $absences = $this->attendance[$employee->getId()]['absences'] ?? 0,
            'lates' => $this->attendance[$employee->getId()]['lates'] ?? 0,
            // Absences : le salaire proposé est le net du bulletin, calculé comme lui (un jour = brut / 26, puis CNSS et impôt)
            'payslipNet' => $payslipNet = (null === $employee->getMonthlySalary() || (0 === $absences && !$employee->isPaidByDay()) || null === $this->staffDays ? null : (int) $this->computeSlip($employee, $month, $this->staffDays)[0]['net']),
            // Net du bulletin du mois, tel qu'il s'imprime aujourd'hui (figé si le mois est clôturé)
            'bulletinNet' => $this->bulletinNet($employee, $month),
            'dailyRate' => $employee->getDailyRate(),
            'payFrequency' => $employee->getPayFrequency(),
            'workedDays' => $employee->isPaidByDay() && null !== $this->staffDays ? $this->staffDays->month($employee, $month)['worked'] : null,
            'absenceDeduction' => null === $payslipNet ? 0 : max(0, (int) ($employee->getMonthlySalary() ?? $salary) - $payslipNet),
            'payments' => array_map(self::payment(...), $payments),
            // À donner aujourd'hui : payé à la journée, seulement les jours déjà travaillés
            'dueNow' => null === $salary ? null : (null === $payroll && $employee->isPaidByDay() && null !== $this->staffDays
                ? max(0, (int) $employee->getDailyRate() * ($this->staffDays->month($employee, $month)['workedToDate'] + $this->staffDays->month($employee, $month)['leave']) + $tips - $paid)
                : max(0, $salary + $tipsApart - $paid)),
        ];
    }

    /** Net à payer du bulletin du mois (pour limiter une avance au net, pas au brut de la fiche) */
    public function netFor(Employee $employee, string $month, StaffDays $staffDays): ?int
    {
        $this->staffDays = $staffDays;

        return $this->bulletinNet($employee, $month);
    }

    private function bulletinNet(Employee $employee, string $month): ?int
    {
        if (null !== ($closed = $this->closedSlip($employee, $month))) {
            return (int) ($closed->getData()['slip']['net'] ?? 0);
        }
        if (null === $employee->getMonthlySalary() || null === $this->staffDays) {
            return null;
        }
        try {
            return (int) $this->computeSlip($employee, $month, $this->staffDays)[0]['net'];
        } catch (BusinessRuleException) {
            return null;
        }
    }

    private static function payment(SalaryPayment $p): array
    {
        return [
            'id' => $p->getId(),
            'employeeId' => $p->getEmployee()->getId(),
            'month' => $p->getMonth(),
            'kind' => $p->getKind(),
            'kindLabel' => match ($p->getKind()) {
                SalaryPayment::ADVANCE => 'Avance',
                SalaryPayment::WEEK => 'Semaine du '.max($p->getWeekStart() ?? new \DateTimeImmutable($p->getMonth().'-01'), new \DateTimeImmutable($p->getMonth().'-01'))->format('d/m'),
                default => 'Solde',
            },
            'weekStart' => $p->getWeekStart()?->format('Y-m-d'),
            'amount' => $p->getAmount(),
            'date' => $p->getPaidOn()->format('Y-m-d'),
            'paymentMethod' => $p->getExpense()->getPaymentMethod()?->value,
            'paymentMethodLabel' => $p->getExpense()->getPaymentMethod()?->label(),
        ];
    }

    private function salaryFor(Employee $employee, string $month): ?int
    {
        return ($this->payrolls($month)[$employee->getId()] ?? null)?->getSalary() ?? $this->defaultSalary($employee, $month);
    }

    /**
     * Salaire proposé pour le mois : le net à payer du bulletin (salaire en brut, absences, payé à la journée),
     * et seulement à défaut le salaire de la fiche. Ainsi on ne verse jamais plus que ce que dit le bulletin.
     */
    private function defaultSalary(Employee $employee, string $month): ?int
    {
        return $this->bulletinNet($employee, $month) ?? $employee->getMonthlySalary();
    }

    /** @return array<int, Payroll> par identifiant de salarié */
    // ---------------------------------------------------------------------------------------------
    // Campagne de paie du mois : préparer → calculer → contrôler → valider → clôturer et déclarer
    // ---------------------------------------------------------------------------------------------

    /**
     * Où en est la paie du mois : étapes faites (qui, quand), contrôles, totaux, barème du mois.
     * ?month=AAAA-MM
     */
    #[Route('/payroll/campaign', methods: ['GET'])]
    public function campaign(Request $request, StaffDays $staffDays): JsonResponse
    {
        $month = self::monthOf(Payload::fromArray($request->query->all())->string('month'));
        $this->applySalaryChanges($month);
        $this->em->flush();
        $run = $this->findRun($month);
        $closedSlips = $this->closedSlips($month);
        ['slips' => $slips] = $this->monthSlips($month, $staffDays);
        $sum = static fn (string $k) => array_sum(array_map(static fn (array $d) => (int) ($d['slip'][$k] ?? 0), $slips));
        $rates = TunisianPayroll::ratesFor($month, $this->cafe()->getPayrollRates());

        return $this->json([
            'month' => $month,
            'monthLabel' => self::label($month),
            'computed' => null === $run?->getComputedAt() ? null : ['at' => $run->getComputedAt()->format(\DATE_ATOM), 'by' => $run->getComputedBy()],
            'validated' => null === $run?->getValidatedAt() ? null : ['at' => $run->getValidatedAt()->format(\DATE_ATOM), 'by' => $run->getValidatedBy()],
            'closed' => [] === $closedSlips ? null : ['at' => $closedSlips[0]->getClosedAt()->format(\DATE_ATOM), 'by' => $closedSlips[0]->getClosedBy()],
            'count' => \count($slips),
            'totals' => ['gross' => $sum('gross'), 'net' => $sum('net'), 'employerCost' => $sum('employerCost'),
                'netToPay' => array_sum(array_map(static fn (array $d) => (int) ($d['netToPay'] ?? 0), $slips))],
            'checks' => $this->checks($month, $slips),
            'rates' => ['since' => $rates['since'], 'sinceLabel' => self::label($rates['since']), 'label' => $rates['label']],
            'secondPerson' => $this->ownerCount() > 1,
            'upcomingChanges' => array_map(self::salaryChangeView(...), $this->em->getRepository(SalaryChange::class)->findBy(['cafe' => $this->cafe(), 'appliedAt' => null], ['effectiveMonth' => 'ASC'])),
        ]);
    }

    /**
     * Valider la paie du mois : { month, password }. Le mot de passe est redemandé. S'il y a plusieurs propriétaires,
     * celui qui a calculé ne peut pas valider (séparation des tâches).
     */
    #[Route('/payroll/validate', methods: ['POST'])]
    public function validateRun(Request $request, UserPasswordHasherInterface $hasher): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $month = self::monthOf($in->string('month'));
        $this->assertOpen($month);
        $run = $this->findRun($month);
        if (null === $run?->getComputedAt()) {
            throw new BusinessRuleException(['Calculez d\'abord les bulletins du mois (étape « Calculer »).']);
        }
        $user = $this->getUser();
        if (!$user instanceof User || !$hasher->isPasswordValid($user, (string) $in->string('password', '', 200))) {
            throw new BusinessRuleException(['Mot de passe incorrect : la validation de la paie demande votre mot de passe.']);
        }
        if ($this->ownerCount() > 1 && $run->getComputedById() === $user->getId()) {
            throw new BusinessRuleException(['Vous avez calculé cette paie : un autre propriétaire doit la valider (celui qui calcule ne valide pas).']);
        }
        $run->validate($user->getName());
        $this->em->flush();

        return $this->json(['month' => $month, 'validated' => ['at' => $run->getValidatedAt()->format(\DATE_ATOM), 'by' => $run->getValidatedBy()]]);
    }

    /**
     * Prime pour toute l'équipe en un clic : { month, amount (DT, brut), label, employeeIds? }.
     * Elle s'ajoute à la prime du mois de chaque salarié payé ce mois-là.
     */
    #[Route('/payroll/bonus-all', methods: ['POST'])]
    public function bonusAll(Request $request): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $month = self::monthOf($in->string('month'));
        $this->assertOpen($month);
        $amount = self::millimes($in, 'amount', 0);
        if ($amount <= 0) {
            throw new BusinessRuleException(['Indiquez le montant de la prime.']);
        }
        $label = $in->string('label', null, 60) ?? 'Prime';
        $only = $in->has('employeeIds') ? $in->ints('employeeIds') : null;
        $given = [];
        foreach ($this->payableEmployees($month) as $employee) {
            if (null !== $only && !\in_array($employee->getId(), $only, true)) {
                continue;
            }
            $extra = $this->extra($employee, $month);
            if (null === $extra) {
                $this->em->persist($extra = new PayrollExtra($employee, $month));
            }
            $previous = $extra->getBonusLabel();
            $extra->update($extra->getOvertimeMinutes(), $extra->getBonus() + $amount,
                null === $previous || $previous === $label ? $label : mb_substr($previous.' + '.$label, 0, 80));
            $given[] = ['employeeId' => $employee->getId(), 'name' => $employee->getName(), 'bonus' => $extra->getBonus()];
        }
        if ([] === $given) {
            throw new BusinessRuleException(['Personne à qui donner la prime ce mois-ci : renseignez d\'abord les salaires.']);
        }
        $this->run($month)->invalidate();
        $this->em->flush();

        return $this->json(['month' => $month, 'label' => $label, 'amount' => $amount, 'employees' => $given, 'total' => $amount * \count($given)]);
    }

    /** Changements de salaire prévus d'un salarié : { month (premier mois au nouveau salaire), salary (DT), note? } */
    #[Route('/payroll/{employeeId}/salary-changes', methods: ['POST'], requirements: ['employeeId' => '\d+'])]
    public function addSalaryChange(int $employeeId, Request $request): JsonResponse
    {
        $employee = $this->own(Employee::class, $employeeId);
        $in = Payload::fromRequest($request);
        $month = self::monthOf($in->string('month'));
        if ($employee->isPaidByDay()) {
            throw new BusinessRuleException(['Ce salarié est payé à la journée : changez le prix de la journée dans sa fiche.']);
        }
        if ($month <= (new \DateTimeImmutable('today'))->format('Y-m')) {
            throw new BusinessRuleException(['Choisissez un mois à venir. Pour ce mois-ci, changez directement le salaire dans la fiche.']);
        }
        $salary = self::millimes($in, 'salary', 0);
        if ($salary <= 0) {
            throw new BusinessRuleException(['Indiquez le nouveau salaire.']);
        }
        $change = new SalaryChange($employee, $month, $salary, $in->string('note', null, 120));
        $this->em->persist($change);
        $this->em->flush();

        return $this->json(self::salaryChangeView($change), 201);
    }

    /**
     * Ce que coûte une augmentation : bulletin d'un mois plein avec le salaire actuel et avec le nouveau.
     * { month (premier mois au nouveau salaire), salary (DT, même base net ou brut que le contrat) }
     */
    #[Route('/payroll/{employeeId}/salary-simulation', methods: ['POST'], requirements: ['employeeId' => '\d+'])]
    public function salarySimulation(int $employeeId, Request $request, StaffDays $staffDays): JsonResponse
    {
        $employee = $this->own(Employee::class, $employeeId);
        $in = Payload::fromRequest($request);
        $month = self::monthOf($in->string('month'));
        if ($employee->isPaidByDay() || null === $employee->getMonthlySalary()) {
            throw new BusinessRuleException(['Indiquez d\'abord un salaire mensuel dans la fiche du salarié.']);
        }
        $new = self::millimes($in, 'salary', 0);
        if ($new <= 0) {
            throw new BusinessRuleException(['Indiquez le nouveau salaire.']);
        }
        // Référence : la paie du mois dernier (le bulletin clôturé s'il existe), refaite avec le nouveau salaire,
        // mêmes absences, heures supplémentaires et primes
        $reference = (new \DateTimeImmutable('first day of last month'))->format('Y-m');
        $hired = $employee->getHiredOn()?->format('Y-m');
        if (null !== $hired && $hired > $reference) {
            $reference = $hired;
        }
        $closed = $this->em->getRepository(ClosedPayslip::class)->findOneBy(['employee' => $employee, 'month' => $reference]);
        $before = null !== $closed ? ($closed->getData()['slip'] ?? null) : null;
        $before ??= $this->computeSlip($employee, $reference, $staffDays)[0];
        $after = $this->computeSlip($employee, $reference, $staffDays, null, $new)[0];
        $keys = ['gross', 'cnss', 'irpp', 'css', 'net', 'cnssEmployer', 'workAccident', 'tfp', 'foprolos', 'employerCost'];
        $pick = static fn (array $s) => array_combine($keys, array_map(static fn (string $k) => (int) ($s[$k] ?? 0), $keys));
        [$before, $after] = [$pick($before), $pick($after)];
        $diff = [];
        foreach ($before as $k => $v) {
            $diff[$k] = $after[$k] - $v;
        }

        return $this->json([
            'month' => $month, 'monthLabel' => self::label($month), 'salaryBasis' => $employee->getSalaryBasis(),
            'reference' => $reference, 'referenceLabel' => self::label($reference), 'referenceClosed' => null !== $closed,
            'before' => $before, 'after' => $after, 'diff' => $diff,
            'perDay' => (int) round($diff['employerCost'] / TunisianPayroll::WORKING_DAYS),
            'perYear' => $diff['employerCost'] * 12,
            'rates' => TunisianPayroll::ratesFor($reference, $this->cafe()->getPayrollRates())['label'],
            'note' => 'Comparaison avec la paie de '.self::label($reference).', refaite avec le nouveau salaire (mêmes absences, heures supplémentaires et primes). Estimation à faire confirmer par votre comptable.',
        ]);
    }

    #[Route('/payroll/salary-changes/{id}', methods: ['DELETE'], requirements: ['id' => '\d+'])]
    public function deleteSalaryChange(int $id): JsonResponse
    {
        $change = $this->em->find(SalaryChange::class, $id);
        if (null === $change || $change->getEmployee()->getCafe() !== $this->cafe()) {
            throw $this->createNotFoundException();
        }
        if (null !== $change->getAppliedAt()) {
            throw new BusinessRuleException(['Ce changement est déjà appliqué : modifiez le salaire dans la fiche.']);
        }
        $this->em->remove($change);
        $this->em->flush();

        return $this->json(['ok' => true]);
    }

    /**
     * Alertes RH : fin de période d'essai, fin de CDD, certificat ou visite médicale, n° CNSS manquant.
     * Dans les 30 jours à venir, ou déjà dépassées.
     */
    #[Route('/payroll/alerts', methods: ['GET'])]
    public function alerts(): JsonResponse
    {
        $today = new \DateTimeImmutable('today');
        $soon = $today->modify('+30 days');
        $alerts = [];
        $add = static function (Employee $e, string $kind, \DateTimeImmutable $date, string $what) use (&$alerts, $today): void {
            $days = (int) $today->diff($date)->format('%r%a');
            $alerts[] = ['employeeId' => $e->getId(), 'name' => $e->getName(), 'kind' => $kind, 'date' => $date->format('Y-m-d'), 'daysLeft' => $days,
                'urgent' => $days <= 7,
                'message' => $days < 0 ? sprintf('%s : dépassé depuis %d jour%s', $what, -$days, -$days > 1 ? 's' : '')
                    : (0 === $days ? sprintf('%s : aujourd\'hui', $what) : sprintf('%s : dans %d jour%s', $what, $days, $days > 1 ? 's' : ''))];
        };
        foreach ($this->em->getRepository(Employee::class)->findBy(['cafe' => $this->cafe(), 'active' => true], ['name' => 'ASC']) as $e) {
            if (null !== $e->getLeftOn()) {
                continue;
            }
            if (null !== ($d = $e->getTrialEnd()) && $d <= $soon && $d >= $today->modify('-7 days')) {
                $add($e, 'trial', $d, 'Fin de la période d\'essai');
            }
            if (null !== ($d = $e->getContractEnd()) && $d <= $soon) {
                $add($e, 'contract', $d, sprintf('Fin du %s', Employee::CONTRACTS[$e->getContractType()]));
            }
            if (null !== ($d = $e->getMedicalDue()) && $d <= $soon) {
                $add($e, 'medical', $d, 'Certificat ou visite médicale');
            }
            if (null === $e->getCnssNumber() && 'sivp' !== $e->getContractType() && null !== $e->getMonthlySalary()) {
                $alerts[] = ['employeeId' => $e->getId(), 'name' => $e->getName(), 'kind' => 'cnss', 'date' => null, 'daysLeft' => null, 'urgent' => false,
                    'message' => 'N° CNSS du salarié manquant (il doit figurer sur le bulletin et la déclaration)'];
            }
        }
        usort($alerts, static fn (array $a, array $b) => [$a['daysLeft'] ?? 9999, $a['name']] <=> [$b['daysLeft'] ?? 9999, $b['name']]);

        return $this->json(['alerts' => [...$this->cafeAlerts($today), ...$alerts]]);
    }

    /**
     * Alertes du café (pas d'un salarié) : paies passées non clôturées, déclarations du moment.
     *
     * @return list<array<string, mixed>>
     */
    private function cafeAlerts(\DateTimeImmutable $today): array
    {
        $alerts = [];
        $open = [];
        for ($m = $today->modify('first day of this month')->modify('-12 months'); $m < $today->modify('first day of this month'); $m = $m->modify('+1 month')) {
            $month = $m->format('Y-m');
            if ([] !== $this->expectedEmployees($month) && [] === $this->closedSlips($month)) {
                $open[] = $month;
            }
        }
        if ([] !== $open) {
            $label = static fn (string $m) => (new \DateTimeImmutable($m.'-01'))->format('m/Y');
            $alerts[] = ['employeeId' => null, 'name' => 'Paie', 'kind' => 'payroll_open', 'month' => $open[0], 'date' => null, 'daysLeft' => null, 'urgent' => \count($open) > 1,
                'message' => 1 === \count($open) ? sprintf('La paie de %s n\'est pas clôturée', $label($open[0]))
                    : sprintf('%d mois de paie ne sont pas clôturés (de %s à %s)', \count($open), $label($open[0]), $label(end($open)))];
        }
        if ([] !== $this->payableEmployees($today->format('Y-m'))) {
            $previous = $today->modify('first day of last month');
            $alerts[] = ['employeeId' => null, 'name' => 'Déclarations', 'kind' => 'declaration', 'date' => null, 'daysLeft' => null, 'urgent' => false,
                'message' => sprintf('Impôts retenus sur les salaires de %s (IRPP) à déclarer et verser ce mois-ci', $previous->format('m/Y'))];
            if (\in_array((int) $today->format('n'), [1, 4, 7, 10], true) && (int) $today->format('j') <= 15) {
                $quarter = intdiv((int) $previous->format('n') - 1, 3) + 1;
                $alerts[] = ['employeeId' => null, 'name' => 'Déclarations', 'kind' => 'declaration', 'date' => $today->format('Y-m-15'), 'daysLeft' => 15 - (int) $today->format('j'), 'urgent' => true,
                    'message' => sprintf('Déclaration CNSS du %de trimestre %s à déposer avant le 15/%s', $quarter, $previous->format('Y'), $today->format('m'))];
            }
        }

        return $alerts;
    }

    /**
     * Écriture comptable de la paie du mois, équilibrée et ventilée par poste (service), selon le plan comptable
     * tunisien (système comptable des entreprises). ?month=AAAA-MM&format=json|csv|html
     * Les comptes sont des propositions à faire valider par le comptable.
     */
    #[Route('/payroll/journal', methods: ['GET'])]
    public function journal(Request $request, StaffDays $staffDays): Response
    {
        $q = Payload::fromArray($request->query->all());
        $month = self::monthOf($q->string('month'));
        ['closed' => $closed, 'slips' => $slips] = $this->monthSlips($month, $staffDays);
        $byService = [];
        $credit = ['453' => 0, '432' => 0, '436' => 0, '421' => 0, '425' => 0];
        foreach ($slips as $d) {
            $s = $d['slip'] ?? [];
            $service = trim((string) ($d['employee']['role'] ?? '')) ?: 'Sans poste';
            $byService[$service] ??= ['640' => 0, '647' => 0, '661' => 0];
            $gross = (int) ($s['gross'] ?? 0) + (int) ($s['severance'] ?? 0);
            $byService[$service]['640'] += $gross;
            $byService[$service]['647'] += (int) ($s['cnssEmployer'] ?? 0) + (int) ($s['workAccident'] ?? 0);
            $byService[$service]['661'] += (int) ($s['tfp'] ?? 0) + (int) ($s['foprolos'] ?? 0);
            $credit['453'] += (int) ($s['cnss'] ?? 0) + (int) ($s['cnssEmployer'] ?? 0) + (int) ($s['workAccident'] ?? 0);
            $credit['432'] += (int) ($s['irpp'] ?? 0) + (int) ($s['css'] ?? 0);
            $credit['436'] += (int) ($s['tfp'] ?? 0) + (int) ($s['foprolos'] ?? 0);
            $net = (int) ($s['net'] ?? 0);
            $advances = min($net, (int) ($d['advances'] ?? 0));
            $credit['421'] += $advances;
            $credit['425'] += $net - $advances;
        }
        ksort($byService);
        $labels = [
            '640' => 'Salaires et compléments de salaires', '647' => 'Charges sociales légales (CNSS patronale, accident du travail)',
            '661' => 'Impôts et taxes sur rémunérations (TFP, FOPROLOS)', '453' => 'Sécurité sociale (CNSS) – cotisations à payer',
            '432' => 'État – impôts retenus à la source (IRPP, CSS)', '436' => 'État – TFP et FOPROLOS à payer',
            '421' => 'Personnel – avances et acomptes (déjà versés)', '425' => 'Personnel – rémunérations dues (net à payer)',
        ];
        $date = (new \DateTimeImmutable($month.'-01'))->modify('last day of this month')->format('Y-m-d');
        $lines = [];
        foreach ($byService as $service => $amounts) {
            foreach ($amounts as $account => $amount) {
                if ($amount > 0) {
                    $lines[] = ['date' => $date, 'account' => (string) $account, 'label' => $labels[$account], 'service' => $service, 'debit' => $amount, 'credit' => 0];
                }
            }
        }
        foreach ($credit as $account => $amount) {
            if ($amount > 0) {
                $lines[] = ['date' => $date, 'account' => (string) $account, 'label' => $labels[$account], 'service' => null, 'debit' => 0, 'credit' => $amount];
            }
        }
        $debit = array_sum(array_column($lines, 'debit'));
        $creditTotal = array_sum(array_column($lines, 'credit'));
        // Écart d'arrondi éventuel (millimes) : porté sur le net à payer pour que l'écriture reste équilibrée
        if ($debit !== $creditTotal && [] !== $lines) {
            $lines[] = ['date' => $date, 'account' => '425', 'label' => 'Écart d\'arrondi', 'service' => null,
                'debit' => max(0, $creditTotal - $debit), 'credit' => max(0, $debit - $creditTotal)];
            $debit = array_sum(array_column($lines, 'debit'));
            $creditTotal = array_sum(array_column($lines, 'credit'));
        }
        $data = [
            'month' => $month, 'monthLabel' => self::label($month), 'closed' => $closed, 'journal' => 'OD – Paie', 'reference' => 'PAIE-'.$month,
            'cafe' => $this->cafe()->getName(), 'lines' => $lines, 'totalDebit' => $debit, 'totalCredit' => $creditTotal, 'balanced' => $debit === $creditTotal,
            'note' => 'Comptes du plan comptable tunisien proposés par Mhasbi : à faire vérifier par votre comptable.',
        ];
        $format = $q->string('format', 'json');
        if ('csv' === $format) {
            $dt = static fn (int $m) => 0 === $m ? '' : number_format($m / 1000, 3, ',', '');
            $out = "\u{FEFF}Journal;Date;Pièce;Compte;Libellé;Service;Débit;Crédit\r\n";
            foreach ($lines as $l) {
                $out .= implode(';', array_map(static fn ($v) => '"'.str_replace('"', '""', (string) $v).'"',
                    [$data['journal'], $l['date'], $data['reference'], $l['account'], $l['label'], $l['service'] ?? '', $dt($l['debit']), $dt($l['credit'])]))."\r\n";
            }
            $out .= sprintf("\"Total\";;;;;;\"%s\";\"%s\"\r\n", $dt($debit), $dt($creditTotal));

            return new Response($out, 200, ['Content-Type' => 'text/csv; charset=utf-8', 'Content-Disposition' => sprintf('attachment; filename="ecriture-paie-%s.csv"', $month)]);
        }
        if ('html' === $format) {
            return $this->render('payroll/journal.html.twig', ['j' => $data]);
        }

        return $this->json($data);
    }

    /**
     * Contrôles avant de valider : ce qui pourrait être faux sur les bulletins du mois.
     *
     * @param array<int, array<string, mixed>> $slips
     *
     * @return list<array{level: string, employeeId: ?int, name: ?string, message: string}>
     */
    private function checks(string $month, array $slips): array
    {
        $checks = [];
        $start = new \DateTimeImmutable($month.'-01');
        $employees = [];
        foreach ($this->em->getRepository(Employee::class)->findBy(['cafe' => $this->cafe()]) as $e) {
            $employees[$e->getId()] = $e;
        }
        foreach ($slips as $id => $d) {
            $e = $employees[$id] ?? null;
            $name = $d['employee']['name'] ?? $e?->getName();
            $s = $d['slip'] ?? [];
            $add = static function (string $level, string $message) use (&$checks, $id, $name): void {
                $checks[] = ['level' => $level, 'employeeId' => $id, 'name' => $name, 'message' => $message];
            };
            if (null === ($d['employee']['cnssNumber'] ?? null) && 'sivp' !== ($d['employee']['contractType'] ?? null)) {
                $add('warn', 'N° CNSS manquant : il doit figurer sur le bulletin et la déclaration.');
            }
            if ((int) ($s['baseGross'] ?? 0) < (int) ($d['smig'] ?? 0) && 'sivp' !== ($d['employee']['contractType'] ?? null)) {
                $add('warn', sprintf('Salaire de base sous le SMIG (%s DT).', Money::format((int) $d['smig'])));
            }
            if (null !== $e && null !== $e->getContractEnd() && $e->getContractEnd() < $start && null === $e->getLeftOn()) {
                $add('warn', sprintf('Contrat terminé le %s mais le salarié est encore dans l\'équipe : prolongez le contrat ou enregistrez son départ.', $e->getContractEnd()->format('d/m/Y')));
            }
            if (null === ($d['employee']['hiredOn'] ?? null)) {
                $add('info', 'Date d\'embauche manquante (ancienneté, congés).');
            }
            if ((int) ($d['paid'] ?? 0) > (int) ($s['net'] ?? 0)) {
                $add('warn', sprintf('Déjà versé %s DT, plus que le net du bulletin (%s DT).', Money::format((int) $d['paid']), Money::format((int) ($s['net'] ?? 0))));
            }
            if ((int) ($s['unpaidDays'] ?? 0) >= 10) {
                $add('info', sprintf('%d jours non payés ce mois-ci : vérifiez les absences.', (int) $s['unpaidDays']));
            }
        }
        foreach ($employees as $e) {
            $leftOn = $e->getLeftOn();
            $present = null !== $leftOn ? $leftOn->format('Y-m') >= $month : $e->isActive();
            if ($present && null === $e->getMonthlySalary() && (null === $e->getHiredOn() || $e->getHiredOn()->format('Y-m') <= $month)) {
                $checks[] = ['level' => 'warn', 'employeeId' => $e->getId(), 'name' => $e->getName(), 'message' => 'Salaire non renseigné : pas de bulletin ce mois-ci.'];
            }
        }
        if (null === $this->cafe()->getEmployerCnss()) {
            $checks[] = ['level' => 'warn', 'employeeId' => null, 'name' => null, 'message' => 'N° CNSS employeur manquant (Informations employeur).'];
        }

        return $checks;
    }

    private function findRun(string $month): ?PayrollRun
    {
        return $this->em->getRepository(PayrollRun::class)->findOneBy(['cafe' => $this->cafe(), 'month' => $month]);
    }

    private function run(string $month): PayrollRun
    {
        $run = $this->findRun($month);
        if (null === $run) {
            $this->em->persist($run = new PayrollRun($this->cafe(), $month));
        }

        return $run;
    }

    private function ownerCount(): int
    {
        return \count(array_filter($this->em->getRepository(User::class)->findBy(['cafe' => $this->cafe()]), static fn (User $u) => AccountRole::Owner === $u->getRole()));
    }

    /**
     * Applique les changements de salaire dont le mois est arrivé. Le mois demandé est ignoré pour un mois à venir :
     * la paie d'un mois futur n'applique pas un changement en avance.
     */
    private function applySalaryChanges(string $month): void
    {
        $current = min($month, (new \DateTimeImmutable('today'))->format('Y-m'));
        $current = max($current, (new \DateTimeImmutable('today'))->format('Y-m'));
        $due = $this->em->createQueryBuilder()->select('c')->from(SalaryChange::class, 'c')
            ->where('c.cafe = :cafe')->andWhere('c.appliedAt IS NULL')->andWhere('c.effectiveMonth <= :month')
            ->setParameter('cafe', $this->cafe())->setParameter('month', $current)
            ->orderBy('c.effectiveMonth', 'ASC')->getQuery()->getResult();
        foreach ($due as $change) {
            $change->apply();
        }
    }

    private static function salaryChangeView(SalaryChange $c): array
    {
        return [
            'id' => $c->getId(), 'employeeId' => $c->getEmployee()->getId(), 'name' => $c->getEmployee()->getName(),
            'month' => $c->getEffectiveMonth(), 'monthLabel' => self::label($c->getEffectiveMonth()), 'salary' => $c->getMonthlySalary(),
            'previousSalary' => $c->getPreviousSalary() ?? $c->getEmployee()->getMonthlySalary(), 'salaryBasis' => $c->getEmployee()->getSalaryBasis(),
            'note' => $c->getNote(), 'applied' => null !== $c->getAppliedAt(),
        ];
    }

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
        $payments = $this->em->getRepository(SalaryPayment::class)->forMonth($this->cafe(), $month, $employee);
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

    public static function label(string $month): string
    {
        return self::MONTHS[(int) substr($month, 5, 2)].' '.substr($month, 0, 4);
    }
}
