<?php

namespace App\Command;

use App\Controller\Api\PayrollController;
use App\Entity\Article;
use App\Entity\CashClosure;
use App\Entity\Employee;
use App\Entity\Expense;
use App\Entity\ExpenseCategory;
use App\Entity\Invoice;
use App\Entity\InvoiceLine;
use App\Entity\PlanningRules;
use App\Entity\Product;
use App\Entity\RecurringExpense;
use App\Entity\SalaryPayment;
use App\Entity\SaleLine;
use App\Entity\Shift;
use App\Entity\Supplier;
use App\Entity\TreasuryTransfer;
use App\Entity\User;
use App\Enum\AccountRole;
use App\Enum\BusinessType;
use App\Enum\DocumentStatus;
use App\Enum\PaymentMethod;
use App\Enum\TreasuryAccount;
use App\Enum\Unit;
use App\Repository\UserRepository;
use App\Service\Accounting\RecurringExpenseGenerator;
use App\Service\Document\ClosureValidator;
use App\Service\Document\InvoiceValidator;
use App\Service\Onboarding\CafeOnboarding;
use App\Service\Payroll\StaffDays;
use App\Service\Planning\PlanningGenerator;
use App\Service\Stock\StockLedger;
use Doctrine\ORM\EntityManagerInterface;
use Symfony\Component\Console\Attribute\AsCommand;
use Symfony\Component\Console\Command\Command;
use Symfony\Component\Console\Input\InputInterface;
use Symfony\Component\Console\Input\InputOption;
use Symfony\Component\Console\Output\OutputInterface;
use Symfony\Component\Console\Style\SymfonyStyle;
use Symfony\Component\PasswordHasher\Hasher\UserPasswordHasherInterface;
use Symfony\Component\Security\Core\Authentication\Token\Storage\TokenStorageInterface;
use Symfony\Component\Security\Core\Authentication\Token\UsernamePasswordToken;

/**
 * Compte de démonstration « une année complète », pour montrer l'application à un client :
 * douze mois de ventes comptées par service, factures fournisseurs, charges, trésorerie,
 * équipe avec contrats, bulletins clôturés chaque mois et salaires versés, planning et présence.
 * Carte du salon de thé Ettawfik ; le restaurant y ajoute ses plats. Données fictives.
 */
#[AsCommand(name: 'app:demo:year', description: 'Crée un café ou un restaurant de démonstration avec une année de données')]
final class YearDemoCommand extends Command
{
    /** Produits de cuisine du restaurant : [unité, commande (quantité, coût HT), seuil]. */
    private const KITCHEN = [
        'Semoule' => [Unit::Gram, 25000, 37_500, 5000],
        'Agneau' => [Unit::Gram, 5000, 150_000, 2000],
        'Poulet' => [Unit::Gram, 10000, 105_000, 3000],
        'Poisson' => [Unit::Gram, 5000, 110_000, 2000],
        'Fruits de mer' => [Unit::Gram, 3000, 105_000, 1000],
        'Pâtes' => [Unit::Gram, 10000, 22_000, 2000],
        'Tomates' => [Unit::Gram, 20000, 30_000, 5000],
        'Légumes' => [Unit::Gram, 20000, 36_000, 5000],
        'Pommes de terre' => [Unit::Gram, 25000, 30_000, 5000],
        'Huile d\'olive' => [Unit::Milliliter, 10000, 130_000, 3000],
        'Harissa' => [Unit::Gram, 5000, 30_000, 1000],
        'Feuilles de brick' => [Unit::Piece, 200, 30_000, 50],
        'Thon' => [Unit::Gram, 5000, 110_000, 1000],
        'Pois chiches' => [Unit::Gram, 10000, 40_000, 2000],
        'Pain' => [Unit::Piece, 100, 20_000, 30],
    ];

    /** Carte du restaurant : [catégorie, prix TTC, recette, ventes midi, ventes soir]. */
    private const DISHES = [
        'Salade tunisienne' => ['Entrées', 7000, ['Tomates' => 200, 'Légumes' => 150, 'Thon' => 30, 'Huile d\'olive' => 20, 'Œufs' => 1], 22, 20],
        'Brik au thon' => ['Entrées', 4500, ['Feuilles de brick' => 1, 'Thon' => 40, 'Œufs' => 1, 'Huile d\'olive' => 30], 28, 24],
        'Lablabi' => ['Entrées', 5000, ['Pois chiches' => 150, 'Pain' => 1, 'Harissa' => 10, 'Huile d\'olive' => 15, 'Œufs' => 1], 16, 6],
        'Couscous à l\'agneau' => ['Plats', 24000, ['Semoule' => 200, 'Agneau' => 250, 'Légumes' => 250, 'Huile d\'olive' => 20, 'Harissa' => 10], 16, 14],
        'Couscous au poisson' => ['Plats', 26000, ['Semoule' => 200, 'Poisson' => 250, 'Légumes' => 250, 'Huile d\'olive' => 20], 8, 9],
        'Ojja' => ['Plats', 14000, ['Tomates' => 250, 'Œufs' => 2, 'Harissa' => 15, 'Huile d\'olive' => 20, 'Pain' => 1], 14, 8],
        'Escalope grillée' => ['Plats', 19000, ['Poulet' => 250, 'Pommes de terre' => 250, 'Légumes' => 100, 'Huile d\'olive' => 30], 20, 18],
        'Poisson grillé' => ['Plats', 34000, ['Poisson' => 450, 'Légumes' => 150, 'Pommes de terre' => 200, 'Huile d\'olive' => 20], 8, 15],
        'Pâtes aux fruits de mer' => ['Plats', 28000, ['Pâtes' => 150, 'Fruits de mer' => 200, 'Tomates' => 150, 'Huile d\'olive' => 20], 8, 13],
        'Kamounia' => ['Plats', 21000, ['Agneau' => 200, 'Légumes' => 50, 'Pain' => 1, 'Huile d\'olive' => 20], 6, 5],
        'Salade de fruits' => ['Desserts', 7000, ['Oranges' => 150, 'Fraises' => 80], 8, 12],
    ];

    /** Équipes : nom => [postes, salaire net convenu, heures, situation (enfants, chef de famille), date d'embauche]. */
    private const CAFE_TEAM = [
        'Sami Ben Ali' => [['Caissier', 'Comptoiriste'], 950_000, 48, 2, '2023-03-01'],
        'Amira Trabelsi' => [['Caissier'], 900_000, 48, 0, '2024-01-15'],
        'Youssef Gharbi' => [['Comptoiriste', 'Serveur'], 900_000, 48, 1, '2022-09-01'],
        'Karim Jaziri' => [['Serveur'], 780_000, 48, 0, '2025-02-01'],
        'Hela Mansouri' => [['Serveur', 'Caissier'], 820_000, 48, 0, '2024-06-01'],
        'Walid Bouazizi' => [['Chicha'], 850_000, 48, 3, '2021-11-01'],
        'Rania Chaabane' => [['Chicha', 'Serveur'], 780_000, 40, 0, '2025-05-01'],
    ];

    private const RESTAURANT_TEAM = [
        'Mourad Hamdi' => [['Chef de cuisine'], 1_800_000, 48, 3, '2020-04-01'],
        'Sonia Khelifi' => [['Cuisinier'], 1_150_000, 48, 2, '2022-02-01'],
        'Nabil Ferchichi' => [['Cuisinier'], 1_100_000, 48, 1, '2023-01-15'],
        'Hamza Riahi' => [['Commis'], 820_000, 48, 0, '2024-09-01'],
        'Imen Dridi' => [['Commis', 'Pâtissière'], 850_000, 48, 0, '2024-03-01'],
        'Ali Saidi' => [['Plongeur'], 720_000, 48, 2, '2023-06-01'],
        'Lotfi Ayari' => [['Plongeur'], 700_000, 48, 0, '2025-01-10'],
        'Sarra Mejri' => [['Responsable de salle'], 1_300_000, 48, 1, '2021-10-01'],
        'Aymen Jlassi' => [['Serveur'], 850_000, 48, 0, '2023-04-01'],
        'Ines Baccouche' => [['Serveur'], 850_000, 48, 0, '2024-02-01'],
        'Bilel Zouari' => [['Serveur'], 820_000, 48, 1, '2024-11-01'],
        'Mariem Ghanmi' => [['Serveur', 'Caissière'], 850_000, 48, 0, '2025-03-01'],
        'Oussama Mathlouthi' => [['Barman'], 950_000, 48, 0, '2022-07-01'],
        'Nour Hammami' => [['Caissière'], 900_000, 48, 2, '2023-09-01'],
    ];

    /** Fournisseurs et ce qu'ils livrent ; le marché est payé en espèces. */
    private const SUPPLIERS = [
        'Torréfaction El Wafa' => ['Café en grain', 'Nescafé', 'Chocolat en poudre', 'Thé', 'Sachet de verveine', 'Sachet d\'infusion', 'Sucre'],
        'Laiterie du Nord' => ['Lait', 'Œufs'],
        'Boissons du Sahel' => ['Soda (bouteille)', 'Canette', 'Eau 0,5 L', 'Eau 1,5 L', 'Boga menthe', 'Boga grenadine'],
        'Pâtisserie Les Délices' => ['Gâteau', 'Cake', 'Croissant', 'Pain', 'Feuilles de brick'],
        'Marché de gros' => ['Menthe fraîche', 'Amandes', 'Pignons', 'Pistaches', 'Oranges', 'Citrons', 'Fraises', 'Tomates', 'Légumes', 'Pommes de terre'],
        'Chicha Pro' => ['Maassel nature', 'Maassel pomme', 'Maassel menthe', 'Maassel raisin', 'Jirak', 'Tabac sec', 'Moatter', 'Charbon', 'Papier aluminium', '3al souple', '3al dure'],
        'Verrerie et emballages' => ['Kes trabelsi', 'Kes sghir', 'Kes kbir', 'Kes cocktail', 'Kes thé', 'Gobelet'],
        'Boucherie Ennasr' => ['Agneau', 'Poulet'],
        'Poissonnerie du Port' => ['Poisson', 'Fruits de mer', 'Thon'],
        'Épicerie Ben Yedder' => ['Semoule', 'Pâtes', 'Huile d\'olive', 'Harissa', 'Pois chiches'],
    ];
    private const CASH_SUPPLIER = 'Marché de gros';

    private string $password = '';
    /** @var array<string, array{0: Unit, 1: int, 2: int, 3: int}> */
    private array $catalog = [];
    /** @var array<string, Product> */
    private array $products = [];
    /** @var array<string, Supplier> */
    private array $suppliers = [];
    private int $invoiceNumber = 1000;

    public function __construct(
        private readonly CafeOnboarding $onboarding,
        private readonly UserRepository $users,
        private readonly EntityManagerInterface $em,
        private readonly ClosureValidator $closureValidator,
        private readonly InvoiceValidator $invoiceValidator,
        private readonly RecurringExpenseGenerator $recurring,
        private readonly StockLedger $ledger,
        private readonly PlanningGenerator $generator,
        private readonly PayrollController $payroll,
        private readonly StaffDays $staffDays,
        private readonly TokenStorageInterface $tokens,
        private readonly UserPasswordHasherInterface $hasher,
    ) {
        parent::__construct();
    }

    protected function configure(): void
    {
        $this
            ->addOption('for', null, InputOption::VALUE_REQUIRED, 'Identifiant des comptes : « oliviers » crée oliviers@, oliviers.gerant@ et oliviers.salarie@mhasbi.test')
            ->addOption('type', null, InputOption::VALUE_REQUIRED, 'cafe ou restaurant', 'cafe')
            ->addOption('cafe', null, InputOption::VALUE_REQUIRED, 'Nom de l\'établissement')
            ->addOption('password', null, InputOption::VALUE_REQUIRED, 'Mot de passe des trois comptes')
            ->addOption('if-missing', null, InputOption::VALUE_NONE, 'Ne rien faire si le compte existe déjà')
            ->addOption('no-sales', null, InputOption::VALUE_NONE, 'Sans ventes ni carte de démonstration : elles viendront d\'un historique importé (Analyses → Importer)');
    }

    protected function execute(InputInterface $input, OutputInterface $output): int
    {
        $io = new SymfonyStyle($input, $output);
        $for = (string) $input->getOption('for');
        $this->password = (string) $input->getOption('password');
        $type = BusinessType::tryFrom((string) $input->getOption('type'));
        if (!preg_match('/^[a-z][a-z0-9-]{1,30}$/', $for) || \strlen($this->password) < 8 || !\in_array($type, [BusinessType::Cafe, BusinessType::Restaurant], true)) {
            $io->error('--for (minuscules), --password (8 caractères au moins) et --type (cafe ou restaurant) sont attendus.');

            return Command::INVALID;
        }
        $restaurant = BusinessType::Restaurant === $type;
        [$ownerEmail, $managerEmail, $employeeEmail] = ["$for@mhasbi.test", "$for.gerant@mhasbi.test", "$for.salarie@mhasbi.test"];
        $existing = $this->users->findOneBy(['email' => $ownerEmail]);
        // Compte resté à moitié (serveur redémarré pendant la création) : il est refait ; la paie clôturée vient en dernier
        $finished = null !== $existing && [] !== $this->em->getRepository(\App\Entity\ClosedPayslip::class)->findBy(['cafe' => $existing->getCafe()], null, 1);
        if ($finished && $input->getOption('if-missing')) {
            $io->note(sprintf('Compte déjà présent (%s).', $ownerEmail));

            return Command::SUCCESS;
        }
        if (null !== $existing) {
            $this->em->remove($existing->getCafe());
            $this->em->flush();
        }

        mt_srand($restaurant ? 2027 : 2026);
        $name = (string) ($input->getOption('cafe') ?? ($restaurant ? 'Restaurant Le Jasmin' : 'Café des Oliviers'));
        $owner = $this->onboarding->create($name, $ownerEmail, $this->password, $type);
        $owner->setName('Propriétaire');
        $cafe = $owner->getCafe();
        foreach ([Article::class, Product::class] as $class) {
            foreach ($this->em->getRepository($class)->findBy(['cafe' => $cafe]) as $entity) {
                $this->em->remove($entity);
            }
        }
        $this->em->flush();
        $manager = $this->account($cafe, $managerEmail, 'Gérant', AccountRole::Manager);
        $cashier = $this->account($cafe, $employeeEmail, 'Caisse', AccountRole::Employee);

        // Carte : celle du salon de thé Ettawfik ; au restaurant, moins de chichas et les plats en plus
        $this->catalog = array_map(static fn (array $p) => [$p[0], $p[1], $p[2], $p[3]], TearoomDemoCommand::PRODUCTS) + ($restaurant ? self::KITCHEN : []);
        foreach ($this->catalog as $productName => [$unit, , , $threshold]) {
            $this->products[$productName] = (new Product($cafe, $productName, $unit))->setMinThreshold($threshold)
                ->setShiftCheck(isset(TearoomDemoCommand::PRODUCTS[$productName]) && TearoomDemoCommand::PRODUCTS[$productName][4]);
            $this->em->persist($this->products[$productName]);
        }
        $menu = [];
        foreach (TearoomDemoCommand::ARTICLES as $article => [$category, $price, $recipe, $morning, $evening]) {
            // Au restaurant, la salle sert surtout des boissons et quelques chichas le soir
            $scale = !$restaurant ? 0.8 : ('Chichas' === $category ? 0.15 : 0.3);
            $menu[$article] = [$category, $price, $recipe, $morning * $scale, $evening * $scale];
        }
        if ($restaurant) {
            $menu = self::DISHES + $menu;
        }
        if ($input->getOption('no-sales')) {
            $menu = [];
        }
        $articles = [];
        $position = 0;
        foreach ($menu as $article => [$category, $price, $recipe]) {
            $a = (new Article($cafe, $article, $price))->setCategory($category)->setPosition($position++)->setVatRate(19);
            foreach ($recipe as $product => $quantity) {
                $a->setIngredient($this->products[$product], $quantity);
            }
            $this->em->persist($articles[$article] = $a);
        }
        foreach (self::SUPPLIERS as $supplierName => $items) {
            if ([] !== array_intersect($items, array_keys($this->catalog))) {
                $this->em->persist($this->suppliers[$supplierName] = new Supplier($cafe, $supplierName));
            }
        }
        $this->em->flush();

        $start = new \DateTimeImmutable('midnight first day of -12 months');
        $today = new \DateTimeImmutable('today');
        $cafe->setTreasuryOpening($restaurant ? 1_500_000 : 800_000, $restaurant ? 25_000_000 : 12_000_000, $start);
        $this->expenses($cafe, $start, $restaurant);

        // Stock de départ : deux semaines de marchandises, livrées la veille de l'ouverture des comptes
        $this->order($start->modify('-1 day'), array_map(static fn (array $p) => 2 * $p[1], $this->catalog));

        $team = $this->team($cafe, $restaurant ? self::RESTAURANT_TEAM : self::CAFE_TEAM, $restaurant);
        $this->em->flush();
        $cashier->setEmployee($team[$restaurant ? 'Nour Hammami' : 'Amira Trabelsi']);
        $cafe->setSalesCount(true, [$manager->getId(), $cashier->getId()]);

        // Ventes comptées service par service ; commandes fournisseurs deux fois par semaine
        $services = $restaurant ? ['Midi' => 3, 'Soir' => 4] : ['Matin' => 3, 'Soir' => 4];
        $used = [];
        $cashSinceDeposit = 0;
        $noSales = (bool) $input->getOption('no-sales');
        for ($day = $start; $day <= $today && !$noSales; $day = $day->modify('+1 day')) {
            $weekday = (int) $day->format('N');
            if (\in_array($weekday, [1, 4], true) && $day > $start) {
                $this->restock($day, $used);
            }
            $month = (int) $day->format('n');
            // Saison : l'été et les fêtes de fin d'année remplissent la salle ; janvier et février sont calmes
            $season = match (true) { \in_array($month, [6, 7, 8], true) => 1.2, 9 === $month, 12 === $month => 1.08, \in_array($month, [1, 2], true) => 0.9, default => 1.0 };
            $ramadan = self::ramadan($day);
            foreach ($services as $service => $column) {
                if ($day == $today && 'Soir' === $service) {
                    continue;
                }
                $factor = $season * ($weekday >= 6 ? 1.25 : 1.0) * (5 === $weekday && 'Soir' === $service ? 1.1 : 1.0);
                // Ramadan : la journée est calme, la soirée très animée
                if ($ramadan) {
                    $factor *= 'Soir' === $service ? 1.45 : 0.35;
                }
                if ($restaurant && 1 === $weekday) {
                    $factor *= 0.7;
                }
                $closure = (new CashClosure($cafe, $service))->setBusinessDate($day);
                $total = 0;
                $covers = 0;
                foreach ($menu as $article => $a) {
                    $quantity = (int) round($a[$column] * $factor * mt_rand(80, 120) / 100);
                    if ($quantity <= 0) {
                        continue;
                    }
                    $total += $amount = $quantity * $a[1];
                    if ('Plats' === $a[0]) {
                        $covers += $quantity;
                    }
                    $closure->addLine((new SaleLine($article, $quantity, $amount))->setArticle($articles[$article]));
                    foreach ($a[2] as $product => $perUnit) {
                        $used[$product] = ($used[$product] ?? 0) + $perUnit * $quantity;
                        // Rupture évitée : commande en urgence le jour même
                        if ($this->products[$product]->getQuantity() < $perUnit * $quantity) {
                            $this->order($day, [$product => $this->catalog[$product][1]]);
                        }
                    }
                }
                $card = (int) round($total * ($restaurant ? 0.45 : 0.15) / 1000) * 1000;
                $closure->setAmounts($total, $total - $card, $card);
                if ($restaurant) {
                    $closure->setCovers(max(1, $covers));
                }
                $closure->setCountedCash($total - $card - (0 === mt_rand(0, 14) ? 500 * mt_rand(1, 4) : 0), $cashier);
                $closure->setStatus(DocumentStatus::ToVerify);
                $this->em->persist($closure);
                $this->closureValidator->validate($closure);
                $cashSinceDeposit += $total - $card;
            }
            // Casse du soir
            if ($day < $today) {
                foreach (['Kes thé' => 2, 'Kes sghir' => 2, 'Kes trabelsi' => 1] as $product => $max) {
                    if (($broken = max(0, mt_rand(-2 * $max, $max))) > 0 && $this->products[$product]->getQuantity() >= $broken) {
                        $this->ledger->loss($this->products[$product], $broken, $day, 'Casse · Soir');
                    }
                }
            }
            // Le lundi, les espèces de la semaine partent à la banque (fond de caisse gardé)
            if (1 === $weekday && $cashSinceDeposit > 1_000_000) {
                $deposit = intdiv($cashSinceDeposit - 300_000, 100_000) * 100_000;
                $this->em->persist(new TreasuryTransfer($cafe, $day, TreasuryAccount::Cash, TreasuryAccount::Bank, $deposit, 'Dépôt des espèces à la banque'));
                $cashSinceDeposit -= $deposit;
            }
            // Chaque mois : écrit en base puis libère la mémoire (le serveur n'a que 512 Mo)
            if (1 === (int) $day->format('j')) {
                $this->em->flush();
                [$cafe, $cashier, $articles] = $this->release($cafe, $cashier, $articles);
            }
        }
        $this->em->flush();

        if ($noSales) {
            $this->purchases($cafe, $start, $today);
        }
        $this->em->flush();
        [$cafe, $cashier, $articles] = $this->release($cafe, $cashier, $articles);
        $owner = $this->em->find(User::class, $owner->getId()) ?? $owner;
        $this->salaries($owner, $start, $today);
        $this->em->createQuery('UPDATE App\Entity\Invoice i SET i.createdAt = i.issuedOn WHERE i.cafe = :cafe AND i.issuedOn IS NOT NULL')->setParameter('cafe', $cafe)->execute();

        $io->success(sprintf("%s prêt : un an de données.\nPropriétaire : %s · Gérant : %s · Employé : %s (même mot de passe)",
            $cafe->getName(), $ownerEmail, $managerEmail, $employeeEmail));

        return Command::SUCCESS;
    }

    /**
     * Vide la mémoire de Doctrine et recharge ce dont la boucle a encore besoin.
     *
     * @param array<string, Article> $articles
     *
     * @return array{0: \App\Entity\Cafe, 1: User, 2: array<string, Article>}
     */
    private function release(\App\Entity\Cafe $cafe, User $cashier, array $articles): array
    {
        $ids = [array_map(static fn (Article $a) => $a->getId(), $articles), array_map(static fn (Product $p) => $p->getId(), $this->products), array_map(static fn (Supplier $s) => $s->getId(), $this->suppliers)];
        [$cafeId, $cashierId] = [$cafe->getId(), $cashier->getId()];
        $this->em->clear();
        gc_collect_cycles();
        $find = fn (string $class, array $map) => array_map(fn ($id) => $this->em->find($class, $id), $map);
        $this->products = $find(Product::class, $ids[1]);
        $this->suppliers = $find(Supplier::class, $ids[2]);

        return [$this->em->find(\App\Entity\Cafe::class, $cafeId), $this->em->find(User::class, $cashierId), $find(Article::class, $ids[0])];
    }

    /** Ramadan 2025, 2026 et 2027 (dates approximatives). */
    private static function ramadan(\DateTimeImmutable $day): bool
    {
        foreach ([['2025-03-01', '2025-03-29'], ['2026-02-18', '2026-03-19'], ['2027-02-08', '2027-03-09']] as [$from, $to]) {
            if ($day >= new \DateTimeImmutable($from) && $day <= new \DateTimeImmutable($to)) {
                return true;
            }
        }

        return false;
    }

    private function account(\App\Entity\Cafe $cafe, string $email, string $name, AccountRole $role): User
    {
        $user = (new User($email, $cafe, $role))->setName($name);
        $user->setPassword($this->hasher->hashPassword($user, $this->password));
        $this->em->persist($user);

        return $user;
    }

    /**
     * Commande deux fois par semaine : de quoi tenir jusqu'à la prochaine livraison (d'après les 3 à 4 derniers jours),
     * plus le stock de sécurité.
     *
     * @param array<string, float> $used consommation depuis la dernière commande
     */
    private function restock(\DateTimeImmutable $day, array &$used): void
    {
        $quantities = [];
        foreach ($this->catalog as $product => [, $pack, , $threshold]) {
            $need = 1.25 * ($used[$product] ?? 0) + $threshold - $this->products[$product]->getQuantity();
            if ($need > 0) {
                $quantities[$product] = (int) ceil($need / $pack) * $pack;
            }
        }
        $used = [];
        $this->order($day, $quantities);
    }

    /** Une facture par fournisseur, validée (entrée en stock), payée à 15 jours. @param array<string, int|float> $quantities */
    private function order(\DateTimeImmutable $day, array $quantities): void
    {
        foreach (self::SUPPLIERS as $supplierName => $items) {
            $lines = array_intersect_key($quantities, array_flip($items));
            if ([] === $lines || !isset($this->suppliers[$supplierName])) {
                continue;
            }
            $invoice = (new Invoice($this->suppliers[$supplierName]->getCafe()))->setSupplier($this->suppliers[$supplierName])
                ->setNumber(sprintf('%s-%d', strtoupper(substr(preg_replace('/[^A-Za-z]/', '', $supplierName), 0, 3)), ++$this->invoiceNumber))->setIssuedOn($day);
            $total = 0;
            foreach ($lines as $product => $quantity) {
                [, $pack, $cost] = $this->catalog[$product];
                $packs = max(1, (int) ceil($quantity / $pack));
                $total += $packs * $cost;
                $invoice->addLine((new InvoiceLine($product, $packs, 'u', $cost, $packs * $cost))->mapTo($this->products[$product], $pack));
            }
            $tax = (int) round($total * 0.19);
            $invoice->setTotals($total, $tax, 1_000, $total + $tax + 1_000);
            $invoice->setStatus(DocumentStatus::ToVerify);
            $this->em->persist($invoice);
            $this->invoiceValidator->validate($invoice);
            $invoice->setDueDate($day->modify('+15 days'));
            if ($invoice->getDueDate() < new \DateTimeImmutable('today')) {
                $invoice->markPaid($day->modify(self::CASH_SUPPLIER === $supplierName ? '+0 days' : '+14 days'), self::CASH_SUPPLIER === $supplierName ? PaymentMethod::Cash : PaymentMethod::BankTransfer);
            }
        }
        $this->em->flush();
    }

    /**
     * Sans ventes de démonstration (historique importé ensuite) : les achats de boissons et de denrées
     * de la semaine, environ un tiers des ventes d'un restaurant de ce niveau, avec la saison.
     */
    private function purchases(\App\Entity\Cafe $cafe, \DateTimeImmutable $start, \DateTimeImmutable $today): void
    {
        $food = new ExpenseCategory($cafe, 'Achats de denrées', '6021', true);
        $drinks = new ExpenseCategory($cafe, 'Achats de boissons', '6022', true);
        $this->em->persist($food);
        $this->em->persist($drinks);
        $vendors = [
            [$drinks, 'Société Frigorifique et Brasserie', 0.45],
            [$food, 'Boucherie Ennasr', 0.2],
            [$food, 'Poissonnerie du Port', 0.15],
            [$food, 'Marché de gros', 0.1],
            [$food, 'Épicerie Ben Yedder', 0.1],
        ];
        for ($week = $start->modify('monday this week'); $week <= $today; $week = $week->modify('+7 days')) {
            $month = (int) $week->format('n');
            $season = match (true) { \in_array($month, [5, 6, 10], true) => 1.2, \in_array($month, [2, 3], true) => 0.6, 12 === $month => 0.9, default => 1.0 };
            // Environ 240 000 DT de ventes par mois en moyenne : achats ≈ 33 % des ventes hors taxes
            $weekly = 240_000_000 / 1.19 * 0.33 * 12 / 52 * $season * mt_rand(90, 110) / 100;
            foreach ($vendors as $i => [$category, $vendor, $share]) {
                $day = $week->modify(sprintf('+%d days', $i % 3));
                if ($day < $start || $day > $today) {
                    continue;
                }
                $amount = (int) round($weekly * $share / 1000) * 1000;
                $expense = (new Expense($category, sprintf('Facture %s', $vendor), $day, $amount, (int) round($amount * ($drinks === $category ? 0.19 : 0.07))));
                $expense->markPaid($day->modify('+7 days') > $today ? $today : $day->modify('+7 days'), 'Marché de gros' === $vendor ? PaymentMethod::Cash : PaymentMethod::BankTransfer);
                $this->em->persist($expense);
            }
        }
        $this->em->flush();
    }

    /** Loyer, internet et frais bancaires chaque mois ; électricité et gaz selon la saison ; entretien de temps en temps. */
    private function expenses(\App\Entity\Cafe $cafe, \DateTimeImmutable $start, bool $restaurant): void
    {
        $categories = [];
        foreach ($this->em->getRepository(ExpenseCategory::class)->findBy(['cafe' => $cafe]) as $category) {
            $categories[$category->getName()] = $category;
        }
        $rent = (new RecurringExpense($categories['Loyer'], 'Loyer du local', $restaurant ? 3_500_000 : 2_000_000, 1, $start))->setPayment(PaymentMethod::BankTransfer, true);
        $internet = (new RecurringExpense($categories['Internet et téléphone'], 'Abonnement fibre et téléphone', 89_000, 3, $start))->setPayment(PaymentMethod::Card, true);
        $internet->setAmounts(89_000, 16_910);
        $bank = (new RecurringExpense($categories['Frais bancaires'], 'Frais de tenue de compte et terminal de paiement', $restaurant ? 45_000 : 25_000, 28, $start))->setPayment(PaymentMethod::BankTransfer, true);
        array_map($this->em->persist(...), [$rent, $internet, $bank]);
        $months = ['janvier', 'février', 'mars', 'avril', 'mai', 'juin', 'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre'];
        for ($m = $start; $m < new \DateTimeImmutable('first day of this month'); $m = $m->modify('+1 month')) {
            $n = (int) $m->format('n');
            // Climatisation l'été, chauffage l'hiver
            $power = (int) round(($restaurant ? 1_100_000 : 650_000) * (\in_array($n, [6, 7, 8], true) ? 1.45 : (\in_array($n, [12, 1, 2], true) ? 1.2 : 1.0)) / 1000) * 1000;
            $billed = $m->modify('last day of this month');
            $this->em->persist((new Expense($categories['Électricité, eau, gaz'], 'STEG et SONEDE – '.$months[$n - 1], $billed, $power, (int) round($power * 0.13)))
                ->markPaid($billed->modify('+10 days') > new \DateTimeImmutable('today') ? new \DateTimeImmutable('today') : $billed->modify('+10 days'), PaymentMethod::BankTransfer));
            if (0 === $n % 3) {
                $label = ['Réparation de la machine à café', 'Entretien de la climatisation', 'Plombier', 'Remplacement de chaises'][intdiv($n, 3) - 1];
                $amount = 1000 * mt_rand(120, 450);
                $this->em->persist((new Expense($categories['Entretien et réparations'], $label, $m->modify('+12 days'), $amount, (int) round($amount * 0.19)))->markPaid($m->modify('+12 days'), PaymentMethod::Cash));
            }
            $supplies = 1000 * mt_rand($restaurant ? 180 : 90, $restaurant ? 320 : 160);
            $this->em->persist((new Expense($categories['Fournitures et emballages'], 'Produits d\'entretien, serviettes, sacs', $m->modify('+5 days'), $supplies, (int) round($supplies * 0.19)))->markPaid($m->modify('+5 days'), PaymentMethod::Cash));
        }
        $this->em->flush();
        $this->recurring->generate($cafe, new \DateTimeImmutable('today'));
    }

    /**
     * Équipe, règles du planning, planning du mois dernier au mois prochain avec la présence relevée.
     *
     * @param array<string, array{0: list<string>, 1: int, 2: int, 3: int, 4: string}> $members
     *
     * @return array<string, Employee>
     */
    private function team(\App\Entity\Cafe $cafe, array $members, bool $restaurant): array
    {
        $team = [];
        foreach ($members as $name => [$posts, $salary, $hours, $children, $hired]) {
            $e = new Employee($cafe, $name);
            $e->update($name, $posts[0], sprintf('2%d %03d %03d', mt_rand(0, 9), mt_rand(0, 999), mt_rand(0, 999)), $hours, true);
            $e->setPosts($posts);
            $e->setContract($salary, new \DateTimeImmutable($hired));
            $e->setSituation($children, 0 === mt_rand(0, 3), 'any', []);
            $this->em->persist($team[$name] = $e);
        }
        $all = [1, 1, 1, 1, 1, 1, 1];
        $post = static fn (string $name, array $staff) => ['name' => $name, 'staff' => $staff];
        $rules = $this->em->getRepository(PlanningRules::class)->findOneBy(['cafe' => $cafe]) ?? new PlanningRules($cafe);
        $rules->update($restaurant ? [
            ['label' => 'Midi', 'start' => '10:00', 'end' => '16:00', 'kind' => 'morning', 'staff' => [5, 6, 6, 6, 6, 7, 7], 'posts' => [
                $post('Chef de cuisine', [0, 1, 1, 1, 1, 1, 1]), $post('Cuisinier', $all), $post('Commis', $all), $post('Plongeur', $all),
                $post('Serveur', [1, 1, 1, 1, 1, 2, 2]), $post('Caissière', $all)]],
            ['label' => 'Soir', 'start' => '17:00', 'end' => '23:30', 'kind' => 'evening', 'staff' => [5, 6, 6, 6, 7, 8, 7], 'posts' => [
                $post('Cuisinier', $all), $post('Commis', $all), $post('Plongeur', $all), $post('Responsable de salle', [0, 1, 1, 1, 1, 1, 1]),
                $post('Serveur', [1, 1, 1, 1, 2, 2, 2]), $post('Barman', $all)]],
        ] : [
            ['label' => 'Matin', 'start' => '06:30', 'end' => '14:30', 'kind' => 'morning', 'staff' => [3, 3, 3, 3, 3, 3, 3], 'posts' => [
                $post('Caissier', $all), $post('Comptoiriste', $all), $post('Serveur', $all)]],
            ['label' => 'Soir', 'start' => '14:30', 'end' => '23:00', 'kind' => 'evening', 'staff' => [3, 3, 3, 3, 4, 4, 3], 'posts' => [
                $post('Caissier', $all), $post('Serveur', [0, 0, 0, 0, 1, 1, 0]), $post('Chicha', $all), $post('Comptoiriste', $all)]],
        ], 11, 48, 1);
        $this->em->persist($rules);
        $this->em->flush();

        $today = new \DateTimeImmutable('today');
        $kept = [];
        foreach ([new \DateTimeImmutable('first day of last month'), new \DateTimeImmutable('first day of this month'), new \DateTimeImmutable('first day of next month')] as $first) {
            $result = $this->generator->generate($rules, array_values($team), $first->format('Y-m'), $kept, $first->setTime(0, 0));
            $kept = [];
            foreach ($result['shifts'] as $i => $s) {
                $shift = new Shift($s['employee'], $s['date'], $s['start'], $s['end']);
                $shift->setPost($s['post']);
                if ($s['date'] < $today) {
                    $shift->setAttendance(0 === $i % 41 ? 'absent' : (0 === $i % 13 ? 'late' : 'present'), 0 === $i % 41 ? 'Malade' : null);
                }
                $this->em->persist($kept[] = $shift);
            }
        }

        return $team;
    }

    /**
     * Chaque mois passé : bulletins clôturés, avance en milieu de mois pour certains, solde par virement le dernier jour,
     * cotisations CNSS du trimestre réglées. Mois en cours : deux avances, paie pas encore faite.
     */
    private function salaries(User $owner, \DateTimeImmutable $start, \DateTimeImmutable $today): void
    {
        $cafe = $owner->getCafe();
        // Les bulletins se calculent comme dans l'application, au nom du propriétaire
        $this->tokens->setToken(new UsernamePasswordToken($owner, 'main', $owner->getRoles()));
        $categories = [];
        foreach ($this->em->getRepository(ExpenseCategory::class)->findBy(['cafe' => $cafe]) as $category) {
            $categories[$category->getSystemKey() ?? $category->getName()] = $category;
        }
        $salaries = $categories[ExpenseCategory::SALARIES];
        $team = $this->em->getRepository(Employee::class)->findBy(['cafe' => $cafe]);
        $pay = function (Employee $e, string $month, string $kind, int $amount, \DateTimeImmutable $date, PaymentMethod $method) use ($salaries): void {
            $label = 'advance' === $kind ? sprintf('Avance sur salaire – %s', $e->getName()) : sprintf('Salaire %s – %s', $month, $e->getName());
            $this->em->persist(new SalaryPayment($e, $month, $kind, (new Expense($salaries, $label, $date, $amount))->markPaid($date, $method)));
        };
        for ($m = $start; $m < $today->modify('first day of this month'); $m = $m->modify('+1 month')) {
            $month = $m->format('Y-m');
            $nets = [];
            foreach ($this->payroll->closeMonth($month, $this->staffDays, 'Propriétaire') as $closed) {
                $nets[$closed['employeeId']] = $closed['net'];
            }
            foreach ($team as $i => $e) {
                $net = $nets[$e->getId()] ?? null;
                if (null === $net) {
                    continue;
                }
                $advance = 0 === ($i + (int) $m->format('n')) % 3 ? 200_000 : 0;
                if ($advance > 0) {
                    $pay($e, $month, 'advance', $advance, $m->modify('+14 days'), PaymentMethod::Cash);
                }
                $pay($e, $month, 'balance', $net - $advance, $m->modify('last day of this month'), PaymentMethod::BankTransfer);
            }
            $this->em->flush();
        }
        // Ce mois-ci : deux avances déjà données
        $pay($team[0], $today->format('Y-m'), 'advance', 150_000, $today->modify('-6 days'), PaymentMethod::Cash);
        $pay($team[2], $today->format('Y-m'), 'advance', 100_000, $today->modify('-2 days'), PaymentMethod::Cash);
        $this->em->flush();
        $this->tokens->setToken(null);
    }
}
