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
use App\Enum\BusinessType;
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

    private const MONTHS = ['janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre'];
    public const MANAGER_EMAIL = 'gerante@mhasbi.test';
    public const EMPLOYEE_EMAIL = 'caisse@mhasbi.test';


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
            ->addOption('cafe', null, InputOption::VALUE_REQUIRED, 'Nom du café (avec --for)')
            ->addOption('type', null, InputOption::VALUE_REQUIRED, 'Activité : cafe (par défaut) ou restaurant', 'cafe');
    }

    protected function execute(InputInterface $input, OutputInterface $output): int
    {
        $io = new SymfonyStyle($input, $output);
        $this->password = (string) ($input->getOption('password') ?? self::PASSWORD);
        $type = BusinessType::tryFrom((string) $input->getOption('type'));
        if (!\in_array($type, [BusinessType::Cafe, BusinessType::Restaurant], true)) {
            $io->error('--type : cafe ou restaurant.');

            return Command::INVALID;
        }
        $profile = DemoProfile::for($type);
        $cafeName = 'Café Démo';
        $names = ['Fares', 'Nadia', 'Amira'];
        if (null !== $for = $input->getOption('for')) {
            if (!preg_match('/^[a-z][a-z0-9-]{1,30}$/', (string) $for) || null === $input->getOption('password')) {
                $io->error('--for attend un identifiant en minuscules (ex. salah), avec --password.');

                return Command::INVALID;
            }
            $name = (string) ($input->getOption('name') ?? ucfirst((string) $for));
            [$this->ownerEmail, $this->managerEmail, $this->employeeEmail] = ["$for@mhasbi.test", "$for.gerant@mhasbi.test", "$for.salarie@mhasbi.test"];
            $cafeName = (string) ($input->getOption('cafe') ?? (BusinessType::Restaurant === $type ? "Restaurant de $name" : "Café de $name"));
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

        $owner = $this->onboarding->create($cafeName, $this->ownerEmail, $this->password, $type);
        $owner->setName($names[0]);
        $cafe = $owner->getCafe();
        // Un gérant et un employé (caisse), même mot de passe que le propriétaire
        $manager = $this->account($cafe, $this->managerEmail, $names[1], AccountRole::Manager);
        $cashier = $this->account($cafe, $this->employeeEmail, $names[2], AccountRole::Employee);
        $products = [];
        foreach ($this->em->getRepository(Product::class)->findBy(['cafe' => $cafe]) as $p) {
            $products[$p->getName()] = $p->setMinThreshold($profile['thresholds'][$p->getName()] ?? 0)
                ->setShiftCheck(\in_array($p->getName(), ['Canette de soda', 'Sachet de thé', 'Bouteille d\'eau'], true));
        }
        $articles = [];
        foreach ($this->em->getRepository(\App\Entity\Article::class)->findBy(['cafe' => $cafe]) as $a) {
            $articles[$a->getName()] = $a->setSalePrice($profile['prices'][$a->getName()] ?? 0)->setVatRate(19);
        }
        foreach ($profile['descriptions'] as $article => $description) {
            $articles[$article]->setDescription($description);
        }

        $suppliers = [];
        foreach ($profile['suppliers'] as $key => [$supplierName, $taxId]) {
            $this->em->persist($suppliers[$key] = (new Supplier($cafe, $supplierName))->setTaxId($taxId));
        }
        $this->em->flush();

        // Depuis le 1er du mois dernier : le mois précédent est complet dans « Gestion »
        $start = new \DateTimeImmutable('midnight first day of last month');
        $days = (int) $start->diff(new \DateTimeImmutable('today'))->days;
        $cafe->setTreasuryOpening(400_000, 6_000_000, $start);
        // Les achats suivent un cycle de deux semaines, répété sur toute la période
        for ($cycle = 0; 14 * $cycle < $days; ++$cycle) {
            foreach ($profile['invoices'] as [$key, $number, $offset, $lines]) {
                if (($day = 14 * $cycle + $offset) >= $days) {
                    continue;
                }
                $numbered = 0 === $cycle ? $number : (string) preg_replace_callback('/\d+$/', static fn ($m) => str_pad((string) ((int) $m[0] + 40 * $cycle), \strlen($m[0]), '0', \STR_PAD_LEFT), $number);
                $scaled = array_map(static fn (array $l) => [$l[0], (int) ceil($l[1] * $profile['volume']), ...\array_slice($l, 2)], $lines);
                $this->invoice($suppliers[$key], $numbered, $start->modify("+$day days"), $scaled, $profile['cashSupplier']);
            }
        }

        $cashSinceDeposit = 0;
        for ($day = 0; $day < $days; ++$day) {
            $closure = (new CashClosure($cafe, '1'))->setBusinessDate($start->modify("+$day days"));
            $total = 0;
            // Ventes selon le jour de la semaine, en légère progression d'une semaine à l'autre
            $weekday = (int) $start->modify("+$day days")->format('N') - 1;
            $growth = $profile['volume'] * (1 + 0.03 * intdiv($day, 7));
            foreach ($profile['sales'] as $label => [$article, $quantityOf]) {
                $quantity = (int) round($quantityOf($weekday) * $growth);
                $amount = $quantity * $profile['prices'][$article];
                $total += $amount;
                $closure->addLine((new SaleLine($label, $quantity, $amount))->setArticle($articles[$article]));
            }
            $closure->setAmounts($total, (int) round($total * 0.8), $total - (int) round($total * 0.8));
            if (null !== $profile['ticket']) {
                $closure->setCovers(max(1, (int) round($total / $profile['ticket'])));
            }
            if ($day >= $days - 4) {
                // Les derniers jours, le gérant a compté la caisse ; un écart de 1,5 DT l'avant-veille
                $closure->setCountedCash($closure->getExpectedCash() - ($days - 2 === $day ? 1_500 : 0), $days - 3 === $day ? $manager : $cashier);
            }
            // Chaque lundi, les espèces de la semaine passent à la banque (en gardant un fond de caisse)
            $cashSinceDeposit += (int) round($total * 0.8);
            if ('1' === $start->modify("+$day days")->format('N') && $cashSinceDeposit > 200_000) {
                $deposit = intdiv($cashSinceDeposit - 100_000, 100_000) * 100_000;
                $this->em->persist(new TreasuryTransfer($cafe, $start->modify("+$day days"), TreasuryAccount::Cash, TreasuryAccount::Bank, $deposit, 'Dépôt des espèces à la banque'));
                $cashSinceDeposit -= $deposit;
            }
            $closure->setStatus(DocumentStatus::ToVerify);
            $this->suggester->suggestForClosure($closure);
            $this->em->persist($closure);
            $this->closureValidator->validate($closure);
        }

        $this->accounting($cafe, $start, $profile['repair']);
        $this->planning($cafe, $profile['roles'], $profile['week'], $profile['shiftNote']);
        $this->payroll($cafe, $profile['overtimeNote']);
        $this->em->flush();
        $cashier->setEmployee($this->em->getRepository(\App\Entity\Employee::class)->findOneBy(['cafe' => $cafe, 'name' => 'Amira Trabelsi']));
        // Extension Comptage des ventes : ouverte au gérant et à la caissière
        $cafe->setSalesCount(true, [$manager->getId(), $cashier->getId()]);

        // Pertes déclarées hier et aujourd'hui, pour le résumé du soir
        foreach ($profile['losses'] as [$product, $quantity, $when, $reason]) {
            $this->ledger->loss($products[$product], $quantity, new \DateTimeImmutable($when), $reason);
        }

        // Les factures ont été reçues le jour de leur date
        $this->em->flush();
        $this->em->createQuery('UPDATE App\Entity\Invoice i SET i.createdAt = i.issuedOn WHERE i.cafe = :cafe AND i.issuedOn IS NOT NULL')->setParameter('cafe', $cafe)->execute();

        // Une facture lue et en attente de vérification, pour essayer l'écran de vérification
        // avec sa photo, pour l'affichage côte à côte sur ordinateur
        [$key, $number, $file, $lines, $totals] = $profile['pending'];
        $pages = null === $file ? [] : [$this->storage->store($cafe->getId(), \dirname(__DIR__, 2).'/resources/demo/'.$file, 'jpg')];
        $pending = (new Invoice($cafe, $pages))->setSupplier($suppliers[$key])->setNumber($number)->setIssuedOn(new \DateTimeImmutable('today'))
            ->setConfidence(['number' => 0.97, 'issuedOn' => 0.62]);
        foreach ($lines as [$designation, $quantity, $unitPrice, $lineTotal, $confidence]) {
            $pending->addLine(new InvoiceLine($designation, $quantity, 'u', $unitPrice, $lineTotal, $confidence));
        }
        $pending->setTotals(...$totals);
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

    private function invoice(Supplier $supplier, string $number, \DateTimeImmutable $date, array $lines, string $cashSupplier): void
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
            $invoice->markPaid($date->modify('+5 days'), $cashSupplier === $supplier->getName() ? PaymentMethod::Cash : PaymentMethod::BankTransfer);
        }
        $this->em->flush();
    }

    private function accounting(\App\Entity\Cafe $cafe, \DateTimeImmutable $start, string $repairLabel): void
    {
        $categories = [];
        foreach ($this->em->getRepository(ExpenseCategory::class)->findBy(['cafe' => $cafe]) as $category) {
            $categories[$category->getName()] = $category;
        }
        $rent = (new RecurringExpense($categories['Loyer'], 'Loyer du local', 800_000, 1, $start))->setPayment(PaymentMethod::BankTransfer, true);
        $internet = (new RecurringExpense($categories['Internet et téléphone'], 'Abonnement fibre', 59_000, 3, $start))->setPayment(PaymentMethod::Card, true);
        $internet->setAmounts(59_000, 11_210);
        array_map($this->em->persist(...), [$rent, $internet]);

        $billed = new \DateTimeImmutable('today -8 days');
        $power = (new Expense($categories['Électricité, eau, gaz'], 'Facture STEG '.self::MONTHS[(int) $billed->modify('first day of last month')->format('n') - 1], $billed, 180_000, 34_200))
            ->setDueDate(new \DateTimeImmutable('today +5 days'));
        $repair = (new Expense($categories['Entretien et réparations'], $repairLabel, new \DateTimeImmutable('today -12 days'), 45_000))
            ->markPaid(new \DateTimeImmutable('today -12 days'), PaymentMethod::Cash);
        array_map($this->em->persist(...), [$power, $repair]);
        $this->em->flush();
        $this->recurringGenerator->generate($cafe, new \DateTimeImmutable('today'));
    }

    /** Une équipe de quatre et le planning des deux dernières semaines et de celle-ci. */
    /** Salaires convenus ; mois dernier payé (avance + solde) ; avances du mois en cours. */
    private function payroll(\App\Entity\Cafe $cafe, string $overtimeNote): void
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
            $payroll->update($paid, 'Youssef Gharbi' === $name ? $overtimeNote : null);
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

    /** @param list<string> $roles poste de chacun des quatre employés */
    /**
     * @param array<int, list<array{0: int, 1: int, 2: int}>> $week   jour => [n° de la personne, début, fin]
     * @param array{0: int, 1: int, 2: string}|null             $note   [jour, n° de la personne, note]
     */
    private function planning(\App\Entity\Cafe $cafe, array $roles, array $week, ?array $note): void
    {
        $team = [];
        foreach ([['Sami Ben Ali', $roles[0], 48], ['Amira Trabelsi', $roles[1], 48], ['Youssef Gharbi', $roles[2], 48], ['Karim Jaziri', $roles[3], 32]] as [$name, $role, $hours]) {
            $employee = new \App\Entity\Employee($cafe, $name);
            $employee->update($name, $role, null, $hours, true);
            $employee->setPosts([$role]);
            $this->em->persist($team[] = $employee);
        }
        [$sami, $amira, $youssef, $karim] = $team;
        // Situation de chacun, pour la génération du planning
        $sami->setSituation(1, false, 'morning', []);
        $amira->setSituation(2, false, 'morning', [7]);
        $youssef->setSituation(0, false, 'evening', [1]);
        $karim->setSituation(0, true, 'any', []);
        $rules = $this->em->getRepository(\App\Entity\PlanningRules::class)->findOneBy(['cafe' => $cafe]) ?? new \App\Entity\PlanningRules($cafe);
        // Postes de chaque service, comme sur la feuille de planning de l'établissement
        $posts = static fn (array $shift, array ...$posts) => $shift + ['posts' => array_map(static fn (array $p) => ['name' => $p[0], 'staff' => $p[1]], $posts)];
        $morning = ['label' => 'Matin', 'start' => '07:00', 'end' => '15:00', 'kind' => 'morning'];
        $evening = ['label' => 'Soir', 'start' => '15:00', 'end' => '23:00', 'kind' => 'evening'];
        $rules->update(\in_array('Barman', $roles, true)
            ? [$posts($morning + ['staff' => [2, 2, 2, 2, 2, 1, 2]], ['Serveur', [1, 1, 1, 1, 1, 1, 1]], ['Caissière', [1, 1, 1, 1, 1, 0, 1]]),
               $posts($evening + ['staff' => [1, 1, 1, 1, 2, 2, 1]], ['Barman', [1, 1, 1, 1, 1, 1, 1]], ['Serveur', [0, 0, 0, 0, 1, 1, 0]])]
            : [$posts(['label' => 'Midi', 'start' => '10:00', 'end' => '15:00', 'kind' => 'morning', 'staff' => [3, 2, 3, 3, 3, 2, 2]], ['Cuisinier', [1, 0, 1, 1, 1, 1, 1]], ['Serveur', [1, 1, 1, 1, 1, 1, 1]], ['Caissière', [1, 1, 1, 1, 1, 0, 0]]),
               $posts($evening + ['start' => '18:00', 'staff' => [2, 1, 2, 2, 3, 3, 0]], ['Cuisinier', [1, 0, 1, 1, 1, 1, 0]], ['Serveur', [1, 1, 1, 1, 2, 2, 0]])],
            11, 48, 1);
        $this->em->persist($rules);
        $monday = new \DateTimeImmutable('monday this week');
        $today = new \DateTimeImmutable('today');
        $count = 0;
        foreach ([-14, -7, 0] as $offset) {
            foreach ($week as $day => $shifts) {
                foreach ($shifts as [$who, $from, $to]) {
                    $text = null !== $note && $note[0] === $day && $note[1] === $who ? $note[2] : null;
                    $shift = new \App\Entity\Shift($team[$who], $monday->modify(sprintf('%+d days', $offset + $day)), $from * 60, $to * 60, $text);
                    $shift->setPost($roles[$who]);
                    // Feuille de présence des jours passés : un retard et une absence de temps en temps
                    if ($shift->getDate() < $today) {
                        ++$count;
                        $shift->setAttendance(0 === $count % 17 ? 'absent' : (0 === $count % 9 ? 'late' : 'present'), 0 === $count % 17 ? 'Malade' : null);
                    }
                    $this->em->persist($shift);
                }
            }
        }
    }

}
