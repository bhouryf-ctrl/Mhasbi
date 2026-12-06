<?php

namespace App\Command;

use App\Entity\CashClosure;
use App\Entity\Expense;
use App\Entity\ExpenseCategory;
use App\Entity\Invoice;
use App\Entity\InvoiceLine;
use App\Entity\Product;
use App\Entity\RecurringExpense;
use App\Entity\SaleLine;
use App\Entity\Supplier;
use App\Entity\TreasuryTransfer;
use App\Enum\DocumentStatus;
use App\Enum\PaymentMethod;
use App\Enum\TreasuryAccount;
use App\Service\Accounting\RecurringExpenseGenerator;
use App\Repository\UserRepository;
use App\Service\Document\ClosureValidator;
use App\Service\Document\InvoiceValidator;
use App\Service\Document\MappingSuggester;
use App\Service\Onboarding\CafeOnboarding;
use App\Entity\User;
use App\Enum\AccountRole;
use App\Service\Stock\StockLedger;
use App\Service\Storage\DocumentStorage;
use Symfony\Component\PasswordHasher\Hasher\UserPasswordHasherInterface;
use Doctrine\ORM\EntityManagerInterface;
use Symfony\Component\Console\Attribute\AsCommand;
use Symfony\Component\Console\Command\Command;
use Symfony\Component\Console\Input\InputInterface;
use Symfony\Component\Console\Input\InputOption;
use Symfony\Component\Console\Output\OutputInterface;
use Symfony\Component\Console\Style\SymfonyStyle;

/**
 * Café de démonstration pour le prototype : prix, fournisseurs, deux semaines de factures et de clôtures,
 * paiements, charges et trésorerie.
 */
#[AsCommand(name: 'app:demo:seed', description: 'Crée le café de démonstration du prototype')]
final class SeedDemoCommand extends Command
{
    public const EMAIL = 'demo@mhasbi.test';
    public const PASSWORD = 'demo-mhasbi-2026';
    public const MANAGER_EMAIL = 'gerante@mhasbi.test';
    public const EMPLOYEE_EMAIL = 'caisse@mhasbi.test';

    private const PRICES = ['Expresso' => 1_500, 'Noisette' => 1_800, 'Cappuccino' => 3_500, 'Café latte' => 4_000, 'Chocolat chaud' => 4_000, 'Thé' => 1_200, 'Sirop' => 1_000, 'Canette de soda' => 2_500];
    private const THRESHOLDS = ['Café en grain' => 1_500, 'Lait' => 6_000, 'Chocolat en poudre' => 500, 'Sachet de thé' => 30, 'Sirop' => 700, 'Canette de soda' => 24];

    public function __construct(
        private readonly CafeOnboarding $onboarding,
        private readonly UserRepository $users,
        private readonly EntityManagerInterface $em,
        private readonly InvoiceValidator $invoiceValidator,
        private readonly ClosureValidator $closureValidator,
        private readonly RecurringExpenseGenerator $recurringGenerator,
        private readonly MappingSuggester $suggester,
        private readonly DocumentStorage $storage,
        private readonly StockLedger $ledger,
        private readonly UserPasswordHasherInterface $hasher,
    ) {
        parent::__construct();
    }

    private string $password = self::PASSWORD;

    /** Adresses des trois comptes : propriétaire, gérant, employé. */
    private string $ownerEmail = self::EMAIL;
    private string $managerEmail = self::MANAGER_EMAIL;
    private string $employeeEmail = self::EMPLOYEE_EMAIL;

    protected function configure(): void
    {
        $this
            ->addOption('password', null, InputOption::VALUE_REQUIRED, 'Mot de passe des trois comptes (serveur en ligne : ne pas garder celui du dépôt)')
            ->addOption('if-missing', null, InputOption::VALUE_NONE, 'Ne rien faire si le café de démonstration existe déjà')
            // Copie de test pour une personne : « --for=salah » crée salah@, salah.gerant@ et salah.salarie@mhasbi.test
            ->addOption('for', null, InputOption::VALUE_REQUIRED, 'Identifiant d\'un testeur (lettres minuscules) : son propre café de démonstration')
            ->addOption('name', null, InputOption::VALUE_REQUIRED, 'Prénom du testeur (avec --for)')
            ->addOption('cafe', null, InputOption::VALUE_REQUIRED, 'Nom du café (avec --for)');
    }

    protected function execute(InputInterface $input, OutputInterface $output): int
    {
        $io = new SymfonyStyle($input, $output);
        $this->password = (string) ($input->getOption('password') ?? self::PASSWORD);
        $cafeName = 'Café Démo';
        $names = ['Fares', 'Nadia', 'Amira'];
        if (null !== $for = $input->getOption('for')) {
            if (!preg_match('/^[a-z][a-z0-9-]{1,30}$/', (string) $for) || null === $input->getOption('password')) {
                $io->error('--for attend un identifiant en minuscules (ex. salah), avec --password.');

                return Command::INVALID;
            }
            $name = (string) ($input->getOption('name') ?? ucfirst((string) $for));
            [$this->ownerEmail, $this->managerEmail, $this->employeeEmail] = ["$for@mhasbi.test", "$for.gerant@mhasbi.test", "$for.salarie@mhasbi.test"];
            $cafeName = (string) ($input->getOption('cafe') ?? "Café de $name");
            $names = [$name, "$name (gérant)", "$name (salarié)"];
        }
        if ($input->getOption('if-missing') && null !== $this->users->findOneBy(['email' => $this->ownerEmail])) {
            $io->note(sprintf('Café de démonstration déjà présent (%s).', $this->ownerEmail));

            return Command::SUCCESS;
        }
        if (null !== $existing = $this->users->findOneBy(['email' => $this->ownerEmail])) {
            $this->em->remove($existing->getCafe());
            $this->em->flush();
        }

        $owner = $this->onboarding->create($cafeName, $this->ownerEmail, $this->password);
        $owner->setName($names[0]);
        $cafe = $owner->getCafe();
        // Un gérant et un employé (caisse), même mot de passe que le propriétaire
        $manager = $this->account($cafe, $this->managerEmail, $names[1], AccountRole::Manager);
        $cashier = $this->account($cafe, $this->employeeEmail, $names[2], AccountRole::Employee);
        $products = [];
        foreach ($this->em->getRepository(Product::class)->findBy(['cafe' => $cafe]) as $p) {
            $products[$p->getName()] = $p->setMinThreshold(self::THRESHOLDS[$p->getName()] ?? 0);
        }
        $articles = [];
        foreach ($this->em->getRepository(\App\Entity\Article::class)->findBy(['cafe' => $cafe]) as $a) {
            $articles[$a->getName()] = $a->setSalePrice(self::PRICES[$a->getName()] ?? 0)->setVatRate(19);
        }
        $articles['Expresso']->setDescription('Pur arabica, torréfié à Tunis');

        $roaster = (new Supplier($cafe, 'Torréfaction du Sud'))->setTaxId('1234567/A/M/000');
        $dairy = new Supplier($cafe, 'Laiterie Centrale');
        $drinks = new Supplier($cafe, 'Boissons & Co');
        array_map($this->em->persist(...), [$roaster, $dairy, $drinks]);
        $this->em->flush();

        $start = new \DateTimeImmutable('today -14 days');
        $cafe->setTreasuryOpening(400_000, 6_000_000, $start);
        $this->invoice($roaster, 'TS-2611', $start, [['Café grain Lavazza 1 kg', 6, 32_000, 'Café en grain', 1000], ['Chocolat poudre 1 kg', 2, 18_000, 'Chocolat en poudre', 1000]]);
        $this->invoice($dairy, 'LC-0412', $start, [['Lait demi-écrémé 1 L', 24, 1_450, 'Lait', 1000]]);
        $this->invoice($drinks, 'BC-889', $start, [['Sirop fraise 70 cl', 3, 8_400, 'Sirop', 700], ['Canette soda 33 cl x24', 3, 19_200, 'Canette de soda', 24], ['Thé vert boîte 100 sachets', 1, 9_500, 'Sachet de thé', 100]]);
        $this->invoice($dairy, 'LC-0419', $start->modify('+3 days'), [['Lait demi-écrémé 1 L', 24, 1_500, 'Lait', 1000]]);
        $this->invoice($roaster, 'TS-2615', $start->modify('+4 days'), [['Café grain Lavazza 1 kg', 4, 32_500, 'Café en grain', 1000]]);
        $this->invoice($roaster, 'TS-2617', $start->modify('+8 days'), [['Café grain Lavazza 1 kg', 6, 33_000, 'Café en grain', 1000]]);
        $this->invoice($dairy, 'LC-0426', $start->modify('+9 days'), [['Lait demi-écrémé 1 L', 24, 1_500, 'Lait', 1000]]);
        $this->invoice($drinks, 'BC-902', $start->modify('+9 days'), [['Canette soda 33 cl x24', 2, 19_200, 'Canette de soda', 24], ['Thé vert boîte 100 sachets', 1, 9_500, 'Sachet de thé', 100]]);

        $labels = ['EXPRESSO' => 'Expresso', 'NOISETTE' => 'Noisette', 'CAPPUCCINO' => 'Cappuccino', 'CAFE LATTE' => 'Café latte', 'CHOCOLAT' => 'Chocolat chaud', 'THE' => 'Thé', 'SIROP' => 'Sirop', 'SODA 33CL' => 'Canette de soda'];
        for ($day = 0; $day < 14; ++$day) {
            $closure = (new CashClosure($cafe, '1'))->setBusinessDate($start->modify("+$day days"));
            $total = 0;
            foreach ($labels as $label => $article) {
                $quantity = match ($article) {
                    'Expresso' => 38 + 3 * $day % 11, 'Noisette' => 12 + $day % 4, 'Cappuccino' => 9 + $day % 3,
                    'Café latte' => 4 + $day % 2, 'Chocolat chaud' => 3 + $day % 3, 'Thé' => 6 + $day % 4,
                    'Sirop' => 5 + $day % 3, default => 6 + $day % 5,
                };
                $amount = $quantity * self::PRICES[$article];
                $total += $amount;
                $closure->addLine((new SaleLine($label, $quantity, $amount))->setArticle($articles[$article]));
            }
            $closure->setAmounts($total, (int) round($total * 0.8), $total - (int) round($total * 0.8));
            if ($day >= 10) {
                // Les derniers jours, le gérant a compté la caisse ; un écart de 1,5 DT l'avant-veille
                $closure->setCountedCash($closure->getExpectedCash() - (12 === $day ? 1_500 : 0), 11 === $day ? $manager : $cashier);
            }
            $closure->setStatus(DocumentStatus::ToVerify);
            $this->suggester->suggestForClosure($closure);
            $this->em->persist($closure);
            $this->closureValidator->validate($closure);
        }

        $this->accounting($cafe, $start);
        $this->planning($cafe);
        $this->payroll($cafe);
        $this->em->flush();
        $cashier->setEmployee($this->em->getRepository(\App\Entity\Employee::class)->findOneBy(['cafe' => $cafe, 'name' => 'Amira Trabelsi']));

        // Pertes déclarées hier et aujourd'hui, pour le résumé du soir
        $this->ledger->loss($products['Lait'], 2_000, new \DateTimeImmutable('yesterday'), 'Bouteilles renversées');
        $this->ledger->loss($products['Canette de soda'], 2, new \DateTimeImmutable('yesterday'), 'Canettes cabossées');
        $this->ledger->loss($products['Lait'], 1_000, new \DateTimeImmutable('today'), 'Lait tourné');

        // Les factures ont été reçues le jour de leur date
        $this->em->flush();
        $this->em->createQuery('UPDATE App\Entity\Invoice i SET i.createdAt = i.issuedOn WHERE i.cafe = :cafe AND i.issuedOn IS NOT NULL')->setParameter('cafe', $cafe)->execute();

        // Une facture lue et en attente de vérification, pour essayer l'écran de vérification
        // avec sa photo, pour l'affichage côte à côte sur ordinateur
        $photo = $this->storage->store($cafe->getId(), \dirname(__DIR__, 2).'/resources/demo/facture-TS-2618.jpg', 'jpg');
        $pending = (new Invoice($cafe, [$photo]))->setSupplier($roaster)->setNumber('TS-2618')->setIssuedOn(new \DateTimeImmutable('today'))
            ->setConfidence(['number' => 0.97, 'issuedOn' => 0.62]);
        $pending->addLine(new InvoiceLine('Café grain Lavazza 1 kg', 3, 'u', 33_000, 99_000));
        $pending->addLine(new InvoiceLine('Gobelets carton 25 cl x50', 2, 'u', 6_500, 12_000, ['total' => 0.55]));
        $pending->setTotals(111_000, 21_090, 1_000, 133_090);
        $pending->setStatus(DocumentStatus::ToVerify);
        $this->suggester->suggestForInvoice($pending);
        $this->em->persist($pending);
        $this->em->flush();

        $io->success(sprintf("Café de démonstration prêt : %s.\nPropriétaire : %s / %s\nGérant : %s · Employé : %s (même mot de passe)\nMenu public : /menu/%s",
            $cafeName, $this->ownerEmail, self::PASSWORD === $this->password ? $this->password : '(mot de passe choisi)', $this->managerEmail, $this->employeeEmail, $cafe->getMenuToken()));

        return Command::SUCCESS;
    }

    /** @param list<array{0: string, 1: float, 2: int, 3: string, 4: float}> $lines */
    private function account(\App\Entity\Cafe $cafe, string $email, string $name, AccountRole $role): User
    {
        $user = (new User($email, $cafe, $role))->setName($name);
        $user->setPassword($this->hasher->hashPassword($user, $this->password));
        $this->em->persist($user);

        return $user;
    }

    private function invoice(Supplier $supplier, string $number, \DateTimeImmutable $date, array $lines): void
    {
        $products = [];
        foreach ($this->em->getRepository(Product::class)->findBy(['cafe' => $supplier->getCafe()]) as $p) {
            $products[$p->getName()] = $p;
        }
        $invoice = (new Invoice($supplier->getCafe()))->setSupplier($supplier)->setNumber($number)->setIssuedOn($date);
        $total = 0;
        foreach ($lines as [$designation, $quantity, $unitPrice, $product, $conversion]) {
            $lineTotal = (int) round($quantity * $unitPrice);
            $total += $lineTotal;
            $invoice->addLine((new InvoiceLine($designation, $quantity, 'u', $unitPrice, $lineTotal))->mapTo($products[$product], $conversion));
        }
        $tax = (int) round($total * 0.19);
        $invoice->setTotals($total, $tax, 1_000, $total + $tax + 1_000);
        $invoice->setStatus(DocumentStatus::ToVerify);
        $this->em->persist($invoice);
        $this->invoiceValidator->validate($invoice);
        // Paiement à 7 jours ; les factures échues sont réglées (laiterie en espèces, les autres par virement)
        $invoice->setDueDate($date->modify('+7 days'));
        if ($invoice->getDueDate() < new \DateTimeImmutable('today')) {
            $invoice->markPaid($date->modify('+5 days'), 'Laiterie Centrale' === $supplier->getName() ? PaymentMethod::Cash : PaymentMethod::BankTransfer);
        }
        $this->em->flush();
    }

    private function accounting(\App\Entity\Cafe $cafe, \DateTimeImmutable $start): void
    {
        $categories = [];
        foreach ($this->em->getRepository(ExpenseCategory::class)->findBy(['cafe' => $cafe]) as $category) {
            $categories[$category->getName()] = $category;
        }
        $rent = (new RecurringExpense($categories['Loyer'], 'Loyer du local', 800_000, 1, $start))->setPayment(PaymentMethod::BankTransfer, true);
        $internet = (new RecurringExpense($categories['Internet et téléphone'], 'Abonnement fibre', 59_000, 3, $start))->setPayment(PaymentMethod::Card, true);
        $internet->setAmounts(59_000, 11_210);
        array_map($this->em->persist(...), [$rent, $internet]);

        $power = (new Expense($categories['Électricité, eau, gaz'], 'Facture STEG novembre', $start->modify('+6 days'), 180_000, 34_200))
            ->setDueDate(new \DateTimeImmutable('today +5 days'));
        $repair = (new Expense($categories['Entretien et réparations'], 'Joint machine à café', $start->modify('+2 days'), 45_000))
            ->markPaid($start->modify('+2 days'), PaymentMethod::Cash);
        array_map($this->em->persist(...), [$power, $repair]);

        foreach ([3, 10] as $day) {
            $this->em->persist(new TreasuryTransfer($cafe, $start->modify("+$day days"), TreasuryAccount::Cash, TreasuryAccount::Bank, 800_000, 'Dépôt des espèces à la banque'));
        }
        $this->em->flush();
        $this->recurringGenerator->generate($cafe, new \DateTimeImmutable('today'));
    }

    /** Une équipe de quatre et le planning des deux dernières semaines et de celle-ci. */
    /** Salaires convenus ; mois dernier payé (avance + solde) ; avances du mois en cours. */
    private function payroll(\App\Entity\Cafe $cafe): void
    {
        $this->em->flush();
        $salaries = $this->em->getRepository(\App\Entity\ExpenseCategory::class)->findOneBy(['cafe' => $cafe, 'systemKey' => \App\Entity\ExpenseCategory::SALARIES]);
        $team = [];
        foreach ($this->em->getRepository(\App\Entity\Employee::class)->findBy(['cafe' => $cafe]) as $e) {
            $team[$e->getName()] = $e;
        }
        $contracts = ['Sami Ben Ali' => 900_000, 'Amira Trabelsi' => 950_000, 'Youssef Gharbi' => 1_000_000, 'Karim Jaziri' => 650_000];
        $pay = function (\App\Entity\Employee $e, string $month, string $kind, int $amount, \DateTimeImmutable $date, PaymentMethod $method) use ($salaries): void {
            $label = 'advance' === $kind ? sprintf('Avance sur salaire – %s', $e->getName()) : sprintf('Salaire %s – %s', $month, $e->getName());
            $expense = (new Expense($salaries, $label, $date, $amount))->markPaid($date, $method);
            $this->em->persist(new \App\Entity\SalaryPayment($e, $month, $kind, $expense));
        };
        $last = new \DateTimeImmutable('first day of last month');
        $lastMonth = $last->format('Y-m');
        $thisMonth = (new \DateTimeImmutable('today'))->format('Y-m');
        foreach ($contracts as $name => $salary) {
            $e = $team[$name];
            $e->setContract($salary, new \DateTimeImmutable('2025-03-01'));
            // Mois dernier : Youssef a fait des heures en plus
            $paid = 'Youssef Gharbi' === $name ? $salary + 80_000 : $salary;
            $payroll = new \App\Entity\Payroll($e, $lastMonth, $paid);
            $payroll->update($paid, 'Youssef Gharbi' === $name ? 'Heures en plus (matchs)' : null);
            $this->em->persist($payroll);
            $advance = 'Karim Jaziri' === $name ? 0 : 150_000;
            if ($advance > 0) {
                $pay($e, $lastMonth, 'advance', $advance, $last->modify('+14 days'), PaymentMethod::Cash);
            }
            $pay($e, $lastMonth, 'balance', $paid - $advance, new \DateTimeImmutable('last day of last month'), PaymentMethod::BankTransfer);
        }
        // Ce mois-ci : deux avances en espèces
        $pay($team['Sami Ben Ali'], $thisMonth, 'advance', 100_000, new \DateTimeImmutable('today -3 days'), PaymentMethod::Cash);
        $pay($team['Karim Jaziri'], $thisMonth, 'advance', 50_000, new \DateTimeImmutable('today -1 day'), PaymentMethod::Cash);
    }

    private function planning(\App\Entity\Cafe $cafe): void
    {
        $team = [];
        foreach ([['Sami Ben Ali', 'Serveur', 48], ['Amira Trabelsi', 'Caissière', 48], ['Youssef Gharbi', 'Barman', 48], ['Karim Jaziri', 'Serveur', 32]] as [$name, $role, $hours]) {
            $employee = new \App\Entity\Employee($cafe, $name);
            $employee->update($name, $role, null, $hours, true);
            $this->em->persist($team[] = $employee);
        }
        [$sami, $amira, $youssef, $karim] = $team;
        // Situation de chacun, pour la génération du planning
        $sami->setSituation(1, false, 'morning', []);
        $amira->setSituation(2, false, 'morning', [7]);
        $youssef->setSituation(0, false, 'evening', [1]);
        $karim->setSituation(0, true, 'any', []);
        $this->em->persist(new \App\Entity\PlanningRules($cafe));
        $monday = new \DateTimeImmutable('monday this week');
        $week = [
            // jour => [employé, début, fin]
            0 => [[$sami, 7, 15], [$amira, 8, 16], [$youssef, 15, 23]],
            1 => [[$sami, 7, 15], [$amira, 8, 16], [$youssef, 15, 23]],
            2 => [[$karim, 7, 15], [$amira, 8, 16], [$youssef, 15, 23]],
            3 => [[$sami, 7, 15], [$amira, 8, 16], [$karim, 15, 23]],
            4 => [[$sami, 7, 15], [$amira, 8, 16], [$youssef, 15, 23], [$karim, 18, 2]],
            5 => [[$sami, 8, 16], [$youssef, 16, 1], [$karim, 18, 2]],
            6 => [[$sami, 8, 16], [$amira, 9, 15], [$youssef, 16, 0]],
        ];
        foreach ([-14, -7, 0] as $offset) {
            foreach ($week as $day => $shifts) {
                foreach ($shifts as [$employee, $from, $to]) {
                    $shift = new \App\Entity\Shift($employee, $monday->modify(sprintf('%+d days', $offset + $day)), $from * 60, $to * 60, 4 === $day && $employee === $karim ? 'Renfort match' : null);
                    $this->em->persist($shift);
                }
            }
        }
    }

}
