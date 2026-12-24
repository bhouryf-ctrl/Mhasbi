<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Api\PaymentInput;
use App\Service\Accounting\DeclaredMonths;
use App\Entity\Expense;
use App\Entity\ExpenseCategory;
use App\Entity\RecurringExpense;
use App\Enum\PaymentMethod;
use App\Exception\BusinessRuleException;
use App\Repository\ExpenseCategoryRepository;
use App\Repository\RecurringExpenseRepository;
use App\Service\Accounting\AccountingReport;
use App\Service\Accounting\GeneralLedger;
use App\Service\Accounting\Period;
use App\Service\Accounting\RecurringExpenseGenerator;
use App\Service\Accounting\StatePayments;
use App\Service\Payroll\StaffDays;
use App\Service\Export\AccountingExport;
use App\Service\Export\LedgerExport;
use Symfony\Component\HttpFoundation\BinaryFileResponse;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\HttpFoundation\ResponseHeaderBag;
use Symfony\Component\Routing\Attribute\Route;

/**
 * Comptabilité simplifiée : catégories, frais généraux, charges récurrentes, états du mois, export.
 */
#[Route('/api')]
final class AccountingController extends ApiController
{
    #[Route('/expense-categories', methods: ['GET'])]
    public function categories(ExpenseCategoryRepository $categories): JsonResponse
    {
        // Les paiements à l'État ont leur propre bouton (« J'ai payé ») : leurs catégories ne se choisissent pas à la main
        $list = array_filter($categories->findBy(['cafe' => $this->cafe()], ['name' => 'ASC']), static fn (ExpenseCategory $c) => !StatePayments::isStateCategory($c));

        return $this->json(array_map($this->presenter->category(...), array_values($list)));
    }

    #[Route('/expense-categories', methods: ['POST'])]
    public function createCategory(Request $request): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $category = new ExpenseCategory($this->cafe(), $in->requiredString('name', 80), $in->requiredString('accountCode', 20), $in->bool('operatingExpense', true));
        $this->em->persist($category);
        $this->flushUnique('Cette catégorie existe déjà.');

        return $this->json($this->presenter->category($category), 201);
    }

    /** Le comptable peut ajuster le compte de chaque catégorie. */
    #[Route('/expense-categories/{id}', methods: ['PATCH'], requirements: ['id' => '\d+'])]
    public function updateCategory(int $id, Request $request): JsonResponse
    {
        $category = $this->own(ExpenseCategory::class, $id);
        $in = Payload::fromRequest($request);
        if ($in->has('name') && null === $category->getSystemKey()) {
            $category->setName($in->requiredString('name', 80));
        }
        if ($in->has('accountCode')) {
            $category->setAccountCode($in->requiredString('accountCode', 20));
        }
        if ($in->has('operatingExpense') && null === $category->getSystemKey()) {
            $category->setOperatingExpense((bool) $in->bool('operatingExpense'));
        }
        if ($in->has('withholdingRate')) {
            $category->setWithholdingRate($in->isNull('withholdingRate') ? null : $in->float('withholdingRate'));
        }
        $this->flushUnique('Cette catégorie existe déjà.');

        return $this->json($this->presenter->category($category));
    }

    /** Charges du mois (?month=AAAA-MM), après génération des charges récurrentes échues. */
    #[Route('/expenses', methods: ['GET'])]
    public function expenses(Request $request, AccountingReport $report, RecurringExpenseGenerator $generator): JsonResponse
    {
        $generator->generate($this->cafe(), new \DateTimeImmutable('today'));
        $period = Period::month($request->query->get('month'));

        return $this->json(array_map($this->presenter->expense(...), $report->expenses($this->cafe(), $period)));
    }

    /** Charge ponctuelle : { categoryId, label, date, amountExclTax, vat?, dueDate?, paymentMethod?, paidOn? } */
    #[Route('/expenses', methods: ['POST'])]
    public function createExpense(Request $request, DeclaredMonths $declared): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $declared->assertOpen($this->cafe(), $in->date('date') ?? new \DateTimeImmutable('today'), 'une charge de ce mois');
        $expense = new Expense(
            $this->category($in),
            $in->requiredString('label', 160),
            $in->date('date') ?? new \DateTimeImmutable('today'),
            ...$this->amounts($in),
        );
        $expense->setDueDate($in->date('dueDate'));
        $expense->setSupplier($in->string('supplierName', null, 120), $in->string('supplierTaxId', null, 30));
        // Retenue à la source : celle demandée, sinon celle de la catégorie (loyer, honoraires) au régime réel
        $expense->setWithholdingRate($in->has('withholdingRate')
            ? ($in->isNull('withholdingRate') ? null : $in->float('withholdingRate'))
            : ('real' === $this->cafe()->getTaxRegime() ? $expense->getCategory()->getWithholdingRate() : null));
        PaymentInput::apply($expense, $in);
        $this->em->persist($expense);
        $this->em->flush();

        return $this->json($this->presenter->expense($expense), 201);
    }

    /** « J'ai payé » à l'État : { kind: cnss|withholding|tfp|vat, amount (millimes), date?, paymentMethod?, period? } */
    #[Route('/state-payments', methods: ['POST'])]
    public function statePayment(Request $request, StatePayments $payments): JsonResponse
    {
        $this->denyAccessUnlessGranted('ROLE_OWNER');
        $in = Payload::fromRequest($request);
        $method = PaymentMethod::tryFrom((string) $in->string('paymentMethod', 'transfer', 10)) ?? PaymentMethod::BankTransfer;
        $expense = $payments->record($this->cafe(), (string) $in->string('kind', '', 20), (int) $in->int('amount'), $in->date('date') ?? new \DateTimeImmutable('today'), $method, $in->string('period', null, 40));

        return $this->json($this->presenter->expense($expense), 201);
    }

    #[Route('/expenses/{id}', methods: ['PATCH'], requirements: ['id' => '\d+'])]
    public function updateExpense(int $id, Request $request, DeclaredMonths $declared): JsonResponse
    {
        $expense = $this->own(Expense::class, $id);
        $in = Payload::fromRequest($request);
        // Le paiement d'une vieille charge reste possible ; son montant, sa date ou sa catégorie non
        if ($in->has('categoryId') || $in->has('label') || $in->has('date') || $in->has('amountExclTax') || $in->has('vat')) {
            $declared->assertOpen($this->cafe(), $expense->getIncurredOn(), 'cette charge');
            $declared->assertOpen($this->cafe(), $in->date('date'), 'une charge de ce mois');
        }
        // Catégorie changée seulement : une ancienne dépense garde la sienne
        if ($in->has('categoryId') && $in->int('categoryId') !== $expense->getCategory()->getId()) {
            $expense->setCategory($this->category($in));
        }
        if ($in->has('label')) {
            $expense->setLabel($in->requiredString('label', 160));
        }
        if ($in->has('date')) {
            $expense->setIncurredOn($in->date('date') ?? throw new BusinessRuleException(['Indiquez la date.']));
        }
        if ($in->has('amountExclTax') || $in->has('vat')) {
            $expense->setAmounts(
                $in->has('amountExclTax') ? $this->positive($in, 'amountExclTax') : $expense->getAmountExclTax(),
                $in->has('vat') ? (int) $in->positiveInt('vat') : $expense->getVat(),
            );
        }
        if ($in->has('dueDate')) {
            $expense->setDueDate($in->date('dueDate'));
        }
        if ($in->has('supplierName') || $in->has('supplierTaxId')) {
            $declared->assertOpen($this->cafe(), $expense->getIncurredOn(), 'cette charge');
            $expense->setSupplier(
                $in->has('supplierName') ? $in->string('supplierName', null, 120) : $expense->getSupplierName(),
                $in->has('supplierTaxId') ? $in->string('supplierTaxId', null, 30) : $expense->getSupplierTaxId(),
            );
        }
        if ($in->has('withholdingRate')) {
            $declared->assertOpen($this->cafe(), $expense->getIncurredOn(), 'cette charge');
            $expense->setWithholdingRate($in->isNull('withholdingRate') ? null : $in->float('withholdingRate'));
        }
        PaymentInput::apply($expense, $in);
        $this->em->flush();

        return $this->json($this->presenter->expense($expense));
    }

    /** Photo de la facture d'une dépense (champ multipart « receipt ») : avec le matricule du fournisseur, sa TVA se déduit */
    #[Route('/expenses/{id}/receipt', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function uploadReceipt(int $id, Request $request, DeclaredMonths $declared, \App\Service\Storage\DocumentStorage $storage): JsonResponse
    {
        $expense = $this->own(Expense::class, $id);
        $declared->assertOpen($this->cafe(), $expense->getIncurredOn(), 'cette charge');
        $file = $request->files->get('receipt');
        if (!$file instanceof \Symfony\Component\HttpFoundation\File\UploadedFile || !$file->isValid()) {
            throw new BusinessRuleException(['Ajoutez la photo de la facture.']);
        }
        $extension = ['image/jpeg' => 'jpg', 'image/png' => 'png', 'image/webp' => 'webp', 'application/pdf' => 'pdf'][$file->getMimeType()] ?? null;
        if (null === $extension) {
            throw new BusinessRuleException(['Photo JPEG, PNG, WebP ou PDF attendue.']);
        }
        if ($file->getSize() > 15 * 1024 * 1024) {
            throw new BusinessRuleException(['Fichier trop lourd (15 Mo au plus).']);
        }
        $old = $expense->getReceipt();
        $expense->setReceipt($storage->store($this->cafe()->getId(), $file->getPathname(), $extension));
        $this->em->flush();
        if (null !== $old) {
            $storage->delete($old);
        }

        return $this->json($this->presenter->expense($expense));
    }

    #[Route('/expenses/{id}/receipt', methods: ['GET'], requirements: ['id' => '\d+'])]
    public function receipt(int $id, \App\Service\Storage\DocumentStorage $storage): \Symfony\Component\HttpFoundation\Response
    {
        $key = $this->own(Expense::class, $id)->getReceipt() ?? throw $this->createNotFoundException();
        try {
            $content = $storage->read($key);
        } catch (\Throwable) {
            throw $this->createNotFoundException();
        }
        $type = ['png' => 'image/png', 'webp' => 'image/webp', 'pdf' => 'application/pdf'][pathinfo($key, \PATHINFO_EXTENSION)] ?? 'image/jpeg';

        return new \Symfony\Component\HttpFoundation\Response($content, 200, ['Content-Type' => $type, 'Cache-Control' => 'private, max-age=86400']);
    }

    #[Route('/expenses/{id}', methods: ['DELETE'], requirements: ['id' => '\d+'])]
    public function deleteExpense(int $id, DeclaredMonths $declared, \App\Service\Storage\DocumentStorage $storage): JsonResponse
    {
        $expense = $this->own(Expense::class, $id);
        $declared->assertOpen($this->cafe(), $expense->getIncurredOn(), 'cette charge');
        if (null !== $expense->getRecurring()) {
            throw new BusinessRuleException(['Charge récurrente : modifiez son montant ou arrêtez le modèle plutôt que de la supprimer.']);
        }
        if (null !== $this->em->getRepository(\App\Entity\SalaryPayment::class)->findOneBy(['expense' => $expense])) {
            throw new BusinessRuleException(['Versement de salaire : annulez-le depuis la paie.']);
        }
        $receipt = $expense->getReceipt();
        $this->em->remove($expense);
        $this->em->flush();
        if (null !== $receipt) {
            $storage->delete($receipt);
        }

        return $this->json(null, 204);
    }

    #[Route('/recurring-expenses', methods: ['GET'])]
    public function recurring(RecurringExpenseRepository $repository): JsonResponse
    {
        return $this->json(array_map($this->presenter->recurring(...), $repository->findBy(['cafe' => $this->cafe()], ['label' => 'ASC'])));
    }

    /**
     * Charge récurrente : { categoryId, label, amountExclTax, vat?, dayOfMonth, startsOn?, paymentMethod?, paidAutomatically? }
     */
    #[Route('/recurring-expenses', methods: ['POST'])]
    public function createRecurring(Request $request, RecurringExpenseGenerator $generator): JsonResponse
    {
        $in = Payload::fromRequest($request);
        [$exclTax, $vat] = $this->amounts($in);
        $model = new RecurringExpense(
            $this->category($in),
            $in->requiredString('label', 160),
            $exclTax,
            (int) $in->positiveInt('dayOfMonth', 1),
            $in->date('startsOn') ?? new \DateTimeImmutable('first day of this month'),
        );
        $model->setAmounts($exclTax, $vat);
        $this->applyRecurringPayment($model, $in);
        $this->em->persist($model);
        $this->em->flush();
        $generator->generate($this->cafe(), new \DateTimeImmutable('today'));

        return $this->json($this->presenter->recurring($model), 201);
    }

    /** Modifie le modèle ; les mois déjà générés ne changent pas. */
    #[Route('/recurring-expenses/{id}', methods: ['PATCH'], requirements: ['id' => '\d+'])]
    public function updateRecurring(int $id, Request $request): JsonResponse
    {
        $model = $this->own(RecurringExpense::class, $id);
        $in = Payload::fromRequest($request);
        if ($in->has('label')) {
            $model->setLabel($in->requiredString('label', 160));
        }
        if ($in->has('categoryId')) {
            $model->setCategory($this->category($in));
        }
        if ($in->has('amountExclTax') || $in->has('vat')) {
            $model->setAmounts(
                $in->has('amountExclTax') ? $this->positive($in, 'amountExclTax') : $model->getAmountExclTax(),
                $in->has('vat') ? (int) $in->positiveInt('vat') : $model->getVat(),
            );
        }
        if ($in->has('dayOfMonth')) {
            $model->setDayOfMonth((int) $in->positiveInt('dayOfMonth'));
        }
        if ($in->has('active')) {
            $model->setActive((bool) $in->bool('active'));
        }
        $this->applyRecurringPayment($model, $in);
        $this->em->flush();

        return $this->json($this->presenter->recurring($model));
    }

    /**
     * Gain du mois (?month=AAAA-MM) : par produit, par jour, par famille (cuisine, boissons, autres) et après les charges.
     */
    #[Route('/reports/profit', methods: ['GET'])]
    public function profit(Request $request, AccountingReport $report, \App\Service\Analytics\ProfitReport $profit, RecurringExpenseGenerator $generator, PayrollController $payroll, StaffDays $staffDays): JsonResponse
    {
        $cafe = $this->cafe();
        $user = $this->getUser();
        if ($user instanceof \App\Entity\User && !$cafe->showsMoneyTo($user)) {
            throw $this->createAccessDeniedException('Les gains sont réservés à ceux qui voient les montants.');
        }
        $generator->generate($cafe, new \DateTimeImmutable('today'));
        $period = Period::month($request->query->get('month'));
        $statement = $report->incomeStatement($cafe, $period, $this->payrollCost($payroll, $staffDays));

        return $this->json($profit->build($cafe, $period, $statement));
    }

    /**
     * États du mois (?month=AAAA-MM) : compte de résultat simplifié, TVA, coût matière,
     * achats par fournisseur, comparaison avec le mois précédent et le même mois de l'an dernier.
     */
    #[Route('/reports/month', methods: ['GET'])]
    public function month(Request $request, AccountingReport $report, RecurringExpenseGenerator $generator, PayrollController $payroll, StaffDays $staffDays): JsonResponse
    {
        $cafe = $this->cafe();
        $generator->generate($cafe, new \DateTimeImmutable('today'));
        $period = Period::month($request->query->get('month'));
        $cost = $this->payrollCost($payroll, $staffDays);
        $statement = $report->incomeStatement($cafe, $period, $cost);
        $previous = $report->incomeStatement($cafe, $period->previous(), $cost);
        $lastYear = $report->incomeStatement($cafe, $period->sameMonthLastYear(), $cost);

        return $this->json([
            'period' => $period->label(),
            'incomeStatement' => $statement,
            'vat' => $report->vat($cafe, $period),
            'materialCost' => $report->materialCost($cafe, $period),
            'purchasesBySupplier' => $report->purchasesBySupplier($cafe, $period),
            'comparison' => [
                'previousMonth' => ['revenueExclTax' => $previous['revenueExclTax'], 'result' => $previous['result']],
                'sameMonthLastYear' => ['revenueExclTax' => $lastYear['revenueExclTax'], 'result' => $lastYear['result']],
            ],
            'notice' => 'Chiffres préparés par l\'application à partir des documents validés : ils ne remplacent pas la comptabilité officielle.',
        ]);
    }

    /** Déclaration mensuelle de TVA préparée (?month=AAAA-MM) : par taux, crédit reporté, à payer ou à reporter. */
    /** Retenues à la source du mois (?month=AAAA-MM) et TCL : à déclarer avec la TVA */
    #[Route('/reports/withholding', methods: ['GET'])]
    public function withholding(Request $request, \App\Service\Accounting\TaxObligations $taxes): JsonResponse
    {
        $this->denyAccessUnlessGranted('ROLE_OWNER');
        $month = Period::month($request->query->get('month'))->from->format('Y-m');

        return $this->json($taxes->withholdings($this->cafe(), $month) + ['tcl' => $taxes->tcl($this->cafe(), $month)]);
    }

    /** Certificat de retenue à remettre au bailleur ou au prestataire (page à imprimer) */
    #[Route('/expenses/{id}/withholding-certificate', methods: ['GET'], requirements: ['id' => '\d+'])]
    public function withholdingCertificate(int $id): \Symfony\Component\HttpFoundation\Response
    {
        $this->denyAccessUnlessGranted('ROLE_OWNER');
        $expense = $this->own(Expense::class, $id);
        if ($expense->getWithholding() <= 0 || null === $expense->getPaidOn()) {
            throw new BusinessRuleException(['Aucune retenue à la source sur ce paiement.']);
        }
        // Reversée à l'État ? un paiement « impôts retenus » noté après ce paiement
        $paidToState = null !== $this->em->createQuery('SELECT e.id FROM App\Entity\Expense e JOIN e.category c WHERE e.cafe = :cafe AND c.systemKey = :key AND e.paidOn >= :on')
            ->setParameters(['cafe' => $this->cafe(), 'key' => 'state_withholding', 'on' => $expense->getPaidOn()])->setMaxResults(1)->getOneOrNullResult();

        return $this->render('accounting/withholding_certificate.html.twig', [
            'e' => $expense, 'cafe' => $this->cafe(), 'today' => new \DateTimeImmutable('today'), 'paidToState' => $paidToState,
            'owner' => $this->getUser() instanceof \App\Entity\User ? $this->getUser()->getDisplayName() : '',
        ]);
    }

    /** Calendrier des échéances fiscales des 12 prochains mois, avec acomptes provisionnels */
    #[Route('/reports/tax-calendar', methods: ['GET'])]
    public function taxCalendar(\App\Service\Accounting\TaxObligations $taxes): JsonResponse
    {
        $this->denyAccessUnlessGranted('ROLE_OWNER');
        $today = new \DateTimeImmutable('today');
        $cafe = $this->cafe();

        return $this->json([
            'events' => $taxes->calendar($cafe, $today),
            'legalForm' => $cafe->getLegalForm(),
            'lastYearTax' => $cafe->getLastYearTax(),
            'advances' => $taxes->advances($cafe, (int) $today->format('Y')),
            'warnings' => array_values(array_filter([
                null === $cafe->getLegalForm() ? 'Dites si vous êtes une personne physique ou une société : les dates limites ne sont pas les mêmes.' : null,
                null === $cafe->getLastYearTax() ? 'Indiquez l\'impôt de l\'an passé (donné par votre comptable) pour calculer vos acomptes provisionnels.' : null,
            ])),
            'notice' => 'Dates habituelles, à vérifier chaque année dans le calendrier fiscal officiel et avec votre comptable.',
        ]);
    }

    #[Route('/reports/vat-return', methods: ['GET'])]
    public function vatReturn(Request $request, \App\Service\Accounting\VatReturn $vat): JsonResponse
    {
        return $this->json($vat->build($this->cafe(), Period::month($request->query->get('month'))));
    }

    /**
     * « Mois déclaré » : { month: AAAA-MM, reference? }. Garde les chiffres déposés et verrouille le mois :
     * ses ventes, factures et charges ne changent plus ; une correction se note sur le mois en cours.
     */
    #[Route('/reports/vat-return/declare', methods: ['POST'])]
    public function declareVat(Request $request, \App\Service\Accounting\VatReturn $vat, DeclaredMonths $declared): JsonResponse
    {
        $this->denyAccessUnlessGranted('ROLE_OWNER');
        $in = Payload::fromRequest($request);
        $month = (string) $in->string('month', '', 7);
        if (1 !== preg_match('/^\d{4}-(0[1-9]|1[0-2])$/', $month)) {
            throw new BusinessRuleException(['Indiquez le mois (AAAA-MM).']);
        }
        $cafe = $this->cafe();
        if ($month >= $cafe->businessDay()->format('Y-m')) {
            throw new BusinessRuleException(['Un mois se déclare une fois fini.']);
        }
        if (null !== $declared->find($cafe, $month)) {
            throw new BusinessRuleException(['Ce mois est déjà déclaré.']);
        }
        $r = $vat->build($cafe, Period::month($month));
        if (true !== ($r['applicable'] ?? false)) {
            throw new BusinessRuleException(['Régime forfaitaire : pas de déclaration mensuelle de TVA.']);
        }
        $user = $this->getUser();
        $this->em->persist(new \App\Entity\DeclaredMonth($cafe, $month, $r['collected'], $r['deductible'], $r['toPay'], $r['creditToCarry'],
            $in->string('reference', null, 60), $user instanceof \App\Entity\User ? $user->getDisplayName() : null));
        $this->em->flush();
        $declared->forget($cafe);

        return $this->json($vat->build($cafe, Period::month($month)), 201);
    }

    /** Archive ZIP pour le comptable (?month=AAAA-MM). */
    #[Route('/exports/accounting', methods: ['GET'])]
    public function export(Request $request, AccountingExport $export, RecurringExpenseGenerator $generator): BinaryFileResponse
    {
        $cafe = $this->cafe();
        $generator->generate($cafe, new \DateTimeImmutable('today'));
        $period = Period::month($request->query->get('month'));
        $response = new BinaryFileResponse($export->build($cafe, $period));
        $response->headers->set('Content-Type', 'application/zip');
        $response->setContentDisposition(ResponseHeaderBag::DISPOSITION_ATTACHMENT, sprintf('mhasbi-comptabilite-%s.zip', $period->label()));
        $response->deleteFileAfterSend();

        return $response;
    }

    /**
     * Comptabilité générale (?from=AAAA-MM&to=AAAA-MM, par défaut de janvier au mois en cours) :
     * écritures en partie double, balance des comptes, état de résultat et bilan simplifiés.
     */
    #[Route('/accounting/ledger', methods: ['GET'])]
    public function ledger(Request $request, GeneralLedger $ledger, RecurringExpenseGenerator $generator, PayrollController $payroll, StaffDays $staffDays): JsonResponse
    {
        $cafe = $this->cafe();
        $generator->generate($cafe, new \DateTimeImmutable('today'));
        $period = $this->ledgerPeriod($request);
        $built = $ledger->entries($cafe, $period, $this->payslips($payroll, $staffDays));
        $balance = GeneralLedger::balance($built['entries']);
        $account = $request->query->get('account');

        return $this->json([
            'from' => $period->from->format('Y-m'), 'to' => $period->to->format('Y-m'),
            'cafe' => ['name' => $cafe->getName(), 'taxId' => $cafe->getTaxId()],
            'balance' => $balance,
            'totals' => ['debit' => array_sum(array_column($balance, 'debit')), 'credit' => array_sum(array_column($balance, 'credit'))],
            'statements' => GeneralLedger::statements($balance),
            'entryCount' => \count($built['entries']),
            // Le journal complet est long : les 300 dernières écritures, ou celles d'un compte
            'entries' => null === $account || '' === $account
                ? \array_slice($built['entries'], -300)
                : array_values(array_filter($built['entries'], static fn (array $e) => \in_array($account, array_column($e['lines'], 'account'), true))),
            'journals' => GeneralLedger::JOURNALS,
            'classes' => GeneralLedger::CLASSES,
            'warnings' => $built['warnings'],
            'notice' => 'Écritures générées automatiquement à partir des documents validés dans Mhasbi. Les numéros de compte suivent le système comptable tunisien et restent à vérifier par un expert-comptable avant tout dépôt officiel (déclarations, états financiers annuels).',
        ]);
    }

    /** Dossier comptable ZIP (?from=AAAA-MM&to=AAAA-MM) : journal, grand livre, balance, résultat, bilan. */
    #[Route('/exports/ledger', methods: ['GET'])]
    public function ledgerExport(Request $request, LedgerExport $export, RecurringExpenseGenerator $generator, PayrollController $payroll, StaffDays $staffDays): BinaryFileResponse
    {
        $cafe = $this->cafe();
        $generator->generate($cafe, new \DateTimeImmutable('today'));
        $period = $this->ledgerPeriod($request);
        $response = new BinaryFileResponse($export->build($cafe, $period, $this->payslips($payroll, $staffDays)));
        $response->headers->set('Content-Type', 'application/zip');
        $response->setContentDisposition(ResponseHeaderBag::DISPOSITION_ATTACHMENT, sprintf('mhasbi-grand-livre-%s-%s.zip', $period->from->format('Y-m'), $period->to->format('Y-m')));
        $response->deleteFileAfterSend();

        return $response;
    }

    /** Bulletins d'un mois (clôturés, sinon calculés), gardés en mémoire pour la requête. */
    private function payslips(PayrollController $payroll, StaffDays $staffDays): \Closure
    {
        $cache = [];

        return static function (string $month) use (&$cache, $payroll, $staffDays): array {
            return $cache[$month] ??= $payroll->slipsForAccounting($month, $staffDays);
        };
    }

    /** Coût employeur des bulletins d'un mois (null si personne n'est payé ce mois-là). */
    private function payrollCost(PayrollController $payroll, StaffDays $staffDays): \Closure
    {
        $slips = $this->payslips($payroll, $staffDays);

        return static function (string $month) use ($slips): ?int {
            if ($month > (new \DateTimeImmutable('today'))->format('Y-m')) {
                return null;
            }
            $list = $slips($month)['slips'];

            return [] === $list ? null : array_sum(array_map(static fn (array $d) => (int) ($d['slip']['employerCost'] ?? 0), $list));
        };
    }

    private function ledgerPeriod(Request $request): Period
    {
        $today = new \DateTimeImmutable('today');

        return Period::months(
            (string) ($request->query->get('from') ?: $today->format('Y').'-01'),
            (string) ($request->query->get('to') ?: $today->format('Y-m')),
        );
    }

    private function category(Payload $in): ExpenseCategory
    {
        $category = $this->own(ExpenseCategory::class, $in->int('categoryId'));
        if (ExpenseCategory::GOODS === $category->getSystemKey()) {
            throw new BusinessRuleException(['Les achats de marchandises passent par le scan des factures.']);
        }
        if (StatePayments::isStateCategory($category)) {
            throw new BusinessRuleException(['Les paiements à l\'État s\'enregistrent avec « J\'ai payé » (Déclarations ou Comptabilité).']);
        }
        // Paie tenue dans Mhasbi : salaires, CNSS et taxes sur salaires sont déjà comptés par la paie. Une dépense
        // de plus les compterait deux fois (le versement d'un salaire passe par la paie, celui de la CNSS par « J'ai payé »).
        if ($this->em->getRepository(\App\Entity\Employee::class)->count(['cafe' => $this->cafe()]) > 0
            && (ExpenseCategory::SALARIES === $category->getSystemKey() || \in_array($category->getAccountCode(), ['640', '647', '661'], true))) {
            throw new BusinessRuleException(['Déjà compté par la paie : versez les salaires dans Paie, et enregistrez les paiements CNSS et impôts avec « J\'ai payé » dans Déclarations.']);
        }

        return $category;
    }

    /** @return array{0: int, 1: int} montant HT et TVA */
    private function amounts(Payload $in): array
    {
        return [$this->positive($in, 'amountExclTax'), (int) $in->positiveInt('vat', 0)];
    }

    private function positive(Payload $in, string $key): int
    {
        $value = (int) $in->int($key);
        if ($value <= 0) {
            throw new BusinessRuleException(['Le montant doit être positif.']);
        }

        return $value;
    }

    private function applyRecurringPayment(RecurringExpense $model, Payload $in): void
    {
        if (!$in->has('paymentMethod') && !$in->has('paidAutomatically')) {
            return;
        }
        $method = $in->has('paymentMethod') ? $in->string('paymentMethod') : $model->getPaymentMethod()?->value;
        $model->setPayment(
            null === $method || '' === $method ? null : (PaymentMethod::tryFrom($method) ?? throw new BusinessRuleException(['Mode de paiement inconnu.'])),
            (bool) $in->bool('paidAutomatically', $model->isPaidAutomatically()),
        );
    }

    private function flushUnique(string $message): void
    {
        try {
            $this->em->flush();
        } catch (\Doctrine\DBAL\Exception\UniqueConstraintViolationException) {
            throw new BusinessRuleException([$message]);
        }
    }
}
