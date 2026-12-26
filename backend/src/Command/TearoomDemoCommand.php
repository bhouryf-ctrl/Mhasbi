<?php

namespace App\Command;

use App\Entity\Article;
use App\Entity\CashClosure;
use App\Entity\Employee;
use App\Entity\PlanningRules;
use App\Entity\Product;
use App\Entity\SaleLine;
use App\Entity\Shift;
use App\Entity\User;
use App\Enum\AccountRole;
use App\Enum\BusinessType;
use App\Enum\DocumentStatus;
use App\Enum\Unit;
use App\Repository\UserRepository;
use App\Service\Document\ClosureValidator;
use App\Service\Onboarding\CafeOnboarding;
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

/**
 * Compte de test d'un salon de thé, d'après les feuilles papier de l'établissement :
 * sa carte (cafés, thés, jus, chichas), son équipe et ses postes (caissier, comptoiriste,
 * serveur, chicha) le matin et le soir, les ventes comptées service par service, la feuille
 * de présence et la passation des verres et du matériel de chicha.
 * Les prix et les coûts sont des estimations, à ajuster par l'établissement.
 */
#[AsCommand(name: 'app:demo:tearoom', description: 'Crée le compte de test d\'un salon de thé (carte, postes, comptages par service)')]
final class TearoomDemoCommand extends Command
{
    /** Produits : [unité, commande (quantité, coût en millimes), seuil, compté à chaque service]. */
    public const PRODUCTS = [
        'Café en grain' => [Unit::Gram, 5000, 160_000, 2000, false],
        'Lait' => [Unit::Milliliter, 30000, 39_000, 10000, false],
        'Thé' => [Unit::Gram, 2000, 24_000, 500, false],
        'Menthe fraîche' => [Unit::Gram, 2000, 8_000, 500, false],
        'Amandes' => [Unit::Gram, 2000, 50_000, 500, false],
        'Pignons' => [Unit::Gram, 1000, 120_000, 300, false],
        'Pistaches' => [Unit::Gram, 1000, 60_000, 300, false],
        'Sucre' => [Unit::Gram, 10000, 12_000, 3000, false],
        'Nescafé' => [Unit::Gram, 1000, 45_000, 300, false],
        'Chocolat en poudre' => [Unit::Gram, 2000, 30_000, 500, false],
        'Sachet de verveine' => [Unit::Piece, 100, 8_000, 20, false],
        'Sachet d\'infusion' => [Unit::Piece, 100, 10_000, 20, false],
        'Soda (bouteille)' => [Unit::Piece, 24, 21_600, 12, false],
        'Canette' => [Unit::Piece, 24, 26_400, 12, false],
        'Eau 0,5 L' => [Unit::Piece, 24, 10_800, 12, false],
        'Eau 1,5 L' => [Unit::Piece, 6, 4_200, 6, false],
        'Boga menthe' => [Unit::Piece, 24, 15_600, 12, false],
        'Boga grenadine' => [Unit::Piece, 24, 15_600, 12, false],
        'Gâteau' => [Unit::Piece, 20, 14_000, 5, false],
        'Cake' => [Unit::Piece, 20, 12_000, 5, false],
        'Croissant' => [Unit::Piece, 30, 13_500, 10, false],
        'Oranges' => [Unit::Gram, 10000, 15_000, 3000, false],
        'Citrons' => [Unit::Gram, 5000, 12_500, 1000, false],
        'Fraises' => [Unit::Gram, 3000, 18_000, 1000, false],
        'Œufs' => [Unit::Piece, 30, 12_000, 10, false],
        'Gobelet' => [Unit::Piece, 100, 5_000, 30, false],
        'Maassel nature' => [Unit::Gram, 1000, 40_000, 300, true],
        'Maassel pomme' => [Unit::Gram, 1000, 45_000, 300, true],
        'Maassel menthe' => [Unit::Gram, 1000, 45_000, 300, true],
        'Maassel raisin' => [Unit::Gram, 1000, 45_000, 300, true],
        'Jirak' => [Unit::Gram, 1000, 60_000, 300, true],
        'Tabac sec' => [Unit::Gram, 1000, 40_000, 300, true],
        'Moatter' => [Unit::Gram, 1000, 70_000, 300, true],
        'Charbon' => [Unit::Gram, 10000, 30_000, 3000, true],
        'Papier aluminium' => [Unit::Piece, 200, 10_000, 50, true],
        '3al souple' => [Unit::Piece, 20, 30_000, 8, true],
        '3al dure' => [Unit::Piece, 20, 40_000, 8, true],
        'Kes trabelsi' => [Unit::Piece, 48, 28_800, 30, true],
        'Kes sghir' => [Unit::Piece, 48, 24_000, 30, true],
        'Kes kbir' => [Unit::Piece, 48, 33_600, 30, true],
        'Kes cocktail' => [Unit::Piece, 24, 24_000, 12, true],
        'Kes thé' => [Unit::Piece, 48, 24_000, 30, true],
    ];

    /** Carte, comme sur la feuille de comptage : [catégorie, prix en millimes, recette, ventes matin, ventes soir]. */
    public const ARTICLES = [
        'Express' => ['Cafés', 1200, ['Café en grain' => 7], 60, 40],
        'Express Sp' => ['Cafés', 1500, ['Café en grain' => 9], 10, 8],
        'Américain' => ['Cafés', 1500, ['Café en grain' => 7], 8, 6],
        'Capucin' => ['Cafés', 1500, ['Café en grain' => 7, 'Lait' => 60], 35, 30],
        'Capucin Sp' => ['Cafés', 1800, ['Café en grain' => 9, 'Lait' => 60], 8, 6],
        'Direct' => ['Cafés', 1800, ['Café en grain' => 7, 'Lait' => 120], 25, 15],
        'Grand direct' => ['Cafés', 2500, ['Café en grain' => 9, 'Lait' => 200], 8, 4],
        'Lait' => ['Cafés', 1200, ['Lait' => 200], 5, 3],
        'Chocolat au lait' => ['Cafés', 2500, ['Chocolat en poudre' => 20, 'Lait' => 200], 3, 8],
        'Nescafé' => ['Cafés', 2000, ['Nescafé' => 3, 'Lait' => 150], 5, 6],
        'Thé' => ['Thés', 1000, ['Thé' => 4, 'Sucre' => 15], 15, 30],
        'Thé menthe' => ['Thés', 1200, ['Thé' => 4, 'Sucre' => 15, 'Menthe fraîche' => 5], 12, 25],
        'Thé amande' => ['Thés', 3000, ['Thé' => 4, 'Sucre' => 15, 'Amandes' => 12], 3, 10],
        'Thé pignon' => ['Thés', 5000, ['Thé' => 4, 'Sucre' => 15, 'Pignons' => 8], 1, 6],
        'Thé pistache' => ['Thés', 4000, ['Thé' => 4, 'Sucre' => 15, 'Pistaches' => 10], 1, 4],
        'Thé infusion' => ['Thés', 1500, ['Sachet d\'infusion' => 1], 2, 4],
        'Verveine' => ['Thés', 1500, ['Sachet de verveine' => 1], 2, 5],
        'Sodas' => ['Boissons fraîches', 2000, ['Soda (bouteille)' => 1], 6, 15],
        'Canette' => ['Boissons fraîches', 2500, ['Canette' => 1], 5, 14],
        'Eau 0,5 L' => ['Boissons fraîches', 1000, ['Eau 0,5 L' => 1], 12, 15],
        'Eau 1,5 L' => ['Boissons fraîches', 1500, ['Eau 1,5 L' => 1], 3, 4],
        'Boga menthe' => ['Boissons fraîches', 1800, ['Boga menthe' => 1], 4, 10],
        'Boga grenadine' => ['Boissons fraîches', 1800, ['Boga grenadine' => 1], 3, 8],
        'Cocktail' => ['Jus', 5000, ['Oranges' => 200, 'Fraises' => 80, 'Lait' => 100], 1, 6],
        'Jus d\'orange' => ['Jus', 3500, ['Oranges' => 400], 4, 8],
        'Citronade' => ['Jus', 2500, ['Citrons' => 150, 'Sucre' => 30], 3, 8],
        'Fraise' => ['Jus', 4000, ['Fraises' => 150, 'Lait' => 150], 1, 5],
        'Lait de poule' => ['Jus', 3000, ['Lait' => 200, 'Œufs' => 1], 1, 3],
        'Gâteau' => ['Viennoiseries', 1500, ['Gâteau' => 1], 6, 4],
        'Cake' => ['Viennoiseries', 1500, ['Cake' => 1], 6, 3],
        'Croissant' => ['Viennoiseries', 1200, ['Croissant' => 1], 15, 2],
        'Chicha vide' => ['Chichas', 2500, ['Papier aluminium' => 1, 'Charbon' => 60], 1, 4],
        'Chicha normale' => ['Chichas', 4000, ['Maassel nature' => 20, 'Papier aluminium' => 1, 'Charbon' => 60], 3, 12],
        'Chicha jirak' => ['Chichas', 6000, ['Jirak' => 20, 'Papier aluminium' => 1, 'Charbon' => 60], 1, 6],
        'Chicha sec' => ['Chichas', 5000, ['Tabac sec' => 15, 'Charbon' => 60], 1, 4],
        'Chicha pomme' => ['Chichas', 5000, ['Maassel pomme' => 20, 'Papier aluminium' => 1, 'Charbon' => 60], 2, 10],
        'Chicha menthe' => ['Chichas', 5000, ['Maassel menthe' => 20, 'Papier aluminium' => 1, 'Charbon' => 60], 1, 6],
        'Chicha raisin' => ['Chichas', 5000, ['Maassel raisin' => 20, 'Papier aluminium' => 1, 'Charbon' => 60], 1, 5],
        'Moatter' => ['Chichas', 6000, ['Moatter' => 20, 'Papier aluminium' => 1, 'Charbon' => 60], 1, 5],
        'Gobelet (à emporter)' => ['Divers', 300, ['Gobelet' => 1], 8, 4],
    ];

    /** Équipe du planning papier : postes que chacun tient, salaire convenu. */
    private const TEAM = [
        'Saber' => [['Caissier', 'Comptoiriste'], 850_000],
        'Aymen' => [['Caissier'], 800_000],
        'Hassen' => [['Caissier', 'Comptoiriste', 'Serveur'], 850_000],
        'Belhassen' => [['Serveur'], 750_000],
        'Ezzeddine' => [['Chicha', 'Comptoiriste'], 800_000],
        'Imed' => [['Chicha', 'Comptoiriste', 'Serveur'], 800_000],
        'Mohamed' => [['Chicha'], 750_000],
        'Fares' => [['Serveur'], 750_000],
    ];

    private string $password = '';

    public function __construct(
        private readonly CafeOnboarding $onboarding,
        private readonly UserRepository $users,
        private readonly EntityManagerInterface $em,
        private readonly ClosureValidator $closureValidator,
        private readonly StockLedger $ledger,
        private readonly PlanningGenerator $generator,
        private readonly UserPasswordHasherInterface $hasher,
    ) {
        parent::__construct();
    }

    protected function configure(): void
    {
        $this
            ->addOption('for', null, InputOption::VALUE_REQUIRED, 'Identifiant des comptes : « ettawfik » crée ettawfik@, ettawfik.gerant@ et ettawfik.salarie@mhasbi.test', 'ettawfik')
            ->addOption('password', null, InputOption::VALUE_REQUIRED, 'Mot de passe des trois comptes')
            ->addOption('cafe', null, InputOption::VALUE_REQUIRED, 'Nom de l\'établissement', 'Salon de thé Ettawfik')
            ->addOption('if-missing', null, InputOption::VALUE_NONE, 'Ne rien faire si le compte existe déjà');
    }

    protected function execute(InputInterface $input, OutputInterface $output): int
    {
        $io = new SymfonyStyle($input, $output);
        $for = (string) $input->getOption('for');
        $this->password = (string) $input->getOption('password');
        if (!preg_match('/^[a-z][a-z0-9-]{1,30}$/', $for) || \strlen($this->password) < 8) {
            $io->error('--for attend un identifiant en minuscules, et --password un mot de passe d\'au moins 8 caractères.');

            return Command::INVALID;
        }
        [$ownerEmail, $managerEmail, $employeeEmail] = ["$for@mhasbi.test", "$for.gerant@mhasbi.test", "$for.salarie@mhasbi.test"];
        $existing = $this->users->findOneBy(['email' => $ownerEmail]);
        if (null !== $existing && $input->getOption('if-missing')) {
            $io->note(sprintf('Compte déjà présent (%s).', $ownerEmail));

            return Command::SUCCESS;
        }
        if (null !== $existing) {
            $this->em->remove($existing->getCafe());
            $this->em->flush();
        }

        mt_srand(2016);
        $owner = $this->onboarding->create((string) $input->getOption('cafe'), $ownerEmail, $this->password, BusinessType::TeaRoom);
        $owner->setName('Propriétaire');
        $cafe = $owner->getCafe();
        // La carte de départ est remplacée par celle du salon de thé
        foreach ([Article::class, Product::class] as $class) {
            foreach ($this->em->getRepository($class)->findBy(['cafe' => $cafe]) as $entity) {
                $this->em->remove($entity);
            }
        }
        $this->em->flush();

        $manager = $this->account($cafe, $managerEmail, 'Gérant', AccountRole::Manager);
        $cashier = $this->account($cafe, $employeeEmail, 'Caisse', AccountRole::Employee);

        $products = [];
        foreach (self::PRODUCTS as $name => [$unit, , , $threshold, $shiftCheck]) {
            $products[$name] = (new Product($cafe, $name, $unit))->setMinThreshold($threshold)->setShiftCheck($shiftCheck);
            $this->em->persist($products[$name]);
        }
        $articles = [];
        $position = 0;
        foreach (self::ARTICLES as $name => [$category, $price, $recipe]) {
            $article = (new Article($cafe, $name, $price))->setCategory($category)->setPosition($position++)->setVatRate(19);
            foreach ($recipe as $product => $quantity) {
                $article->setIngredient($products[$product], $quantity);
            }
            $this->em->persist($articles[$name] = $article);
        }
        $this->em->flush();

        $start = new \DateTimeImmutable('midnight first day of last month');
        $today = new \DateTimeImmutable('today');
        $cafe->setTreasuryOpening(300_000, 4_000_000, $start);
        // Stock de départ : deux commandes de chaque produit
        foreach (self::PRODUCTS as $name => [, $pack, $cost]) {
            $this->ledger->purchase($products[$name], 2 * $pack, 2 * $cost, $start);
        }

        $this->team($cafe);
        $this->em->flush();
        $cashier->setEmployee($this->em->getRepository(Employee::class)->findOneBy(['cafe' => $cafe, 'name' => 'Aymen']));
        // Le gérant remplit la feuille de comptage, et la caisse aussi
        $cafe->setSalesCount(true, [$manager->getId(), $cashier->getId()]);

        // Ventes comptées service par service, jusqu'au matin d'aujourd'hui
        for ($day = $start; $day <= $today; $day = $day->modify('+1 day')) {
            $weekday = (int) $day->format('N');
            foreach (['Matin' => 3, 'Soir' => 4] as $service => $column) {
                if ($day == $today && 'Soir' === $service) {
                    continue;
                }
                $factor = ($weekday >= 6 ? 1.25 : 1.0) * (5 === $weekday && 'Soir' === $service ? 1.1 : 1.0);
                $closure = (new CashClosure($cafe, $service))->setBusinessDate($day);
                $total = 0;
                $need = [];
                foreach (self::ARTICLES as $name => $a) {
                    $quantity = (int) round($a[$column] * $factor * mt_rand(80, 120) / 100);
                    if ($quantity <= 0) {
                        continue;
                    }
                    $amount = $quantity * $a[1];
                    $total += $amount;
                    $closure->addLine((new SaleLine($name, $quantity, $amount))->setArticle($articles[$name]));
                    foreach ($a[2] as $product => $perUnit) {
                        $need[$product] = ($need[$product] ?? 0) + $perUnit * $quantity;
                    }
                }
                // Réassort quand le stock ne couvre plus le service (commande du jour)
                foreach ($need as $product => $quantity) {
                    while ($products[$product]->getQuantity() < $quantity + self::PRODUCTS[$product][3]) {
                        [, $pack, $cost] = self::PRODUCTS[$product];
                        $this->ledger->purchase($products[$product], $pack, $cost, $day);
                    }
                }
                $closure->setAmounts($total, $total, 0);
                $closure->setCountedCash($total - (0 === mt_rand(0, 9) ? 1_000 * mt_rand(1, 3) : 0), $cashier);
                $closure->setStatus(DocumentStatus::ToVerify);
                $this->em->persist($closure);
                $this->closureValidator->validate($closure);
            }
            // Passation du soir : un peu de casse
            if ($day < $today) {
                foreach (['Kes thé' => 3, 'Kes sghir' => 2, 'Kes trabelsi' => 1, '3al souple' => 1] as $product => $max) {
                    $broken = max(0, mt_rand(-$max, $max));
                    if ($broken > 0) {
                        $this->ledger->loss($products[$product], $broken, $day, 'Casse · Soir');
                    }
                }
            }
            // Verres et têtes de chicha remplacés chaque semaine
            if (1 === $weekday) {
                foreach (['Kes thé', 'Kes sghir', 'Kes trabelsi', '3al souple'] as $product) {
                    if ($products[$product]->getQuantity() < self::PRODUCTS[$product][3]) {
                        $this->ledger->purchase($products[$product], self::PRODUCTS[$product][1], self::PRODUCTS[$product][2], $day);
                    }
                }
            }
        }
        $this->em->flush();

        $io->success(sprintf("Salon de thé prêt : %s.\nPropriétaire : %s · Gérant : %s · Employé : %s (même mot de passe)",
            $cafe->getName(), $ownerEmail, $managerEmail, $employeeEmail));

        return Command::SUCCESS;
    }

    private function account(\App\Entity\Cafe $cafe, string $email, string $name, AccountRole $role): User
    {
        $user = (new User($email, $cafe, $role))->setName($name);
        $user->setPassword($this->hasher->hashPassword($user, $this->password));
        $this->em->persist($user);

        return $user;
    }

    /** Équipe, règles du planning par poste, planning du mois dernier au mois prochain, présence relevée. */
    private function team(\App\Entity\Cafe $cafe): void
    {
        $employees = [];
        foreach (self::TEAM as $name => [$posts, $salary]) {
            $e = new Employee($cafe, $name);
            $e->update($name, $posts[0], null, 48, true);
            $e->setPosts($posts);
            $e->setContract($salary, new \DateTimeImmutable('2024-09-01'));
            $this->em->persist($employees[] = $e);
        }
        $all = [1, 1, 1, 1, 1, 1, 1];
        $rules = $this->em->getRepository(PlanningRules::class)->findOneBy(['cafe' => $cafe]) ?? new PlanningRules($cafe);
        $rules->update([
            ['label' => 'Matin', 'start' => '07:00', 'end' => '15:00', 'kind' => 'morning', 'staff' => [3, 3, 3, 3, 3, 5, 5], 'posts' => [
                ['name' => 'Caissier', 'staff' => $all],
                ['name' => 'Comptoiriste', 'staff' => [0, 0, 0, 0, 0, 1, 1]],
                ['name' => 'Serveur', 'staff' => $all],
                ['name' => 'Chicha', 'staff' => [1, 1, 1, 1, 1, 1, 1]],
            ]],
            ['label' => 'Soir', 'start' => '15:00', 'end' => '23:00', 'kind' => 'evening', 'staff' => [4, 4, 4, 4, 4, 4, 4], 'posts' => [
                ['name' => 'Caissier', 'staff' => $all],
                ['name' => 'Comptoiriste', 'staff' => $all],
                ['name' => 'Serveur', 'staff' => $all],
                ['name' => 'Chicha', 'staff' => $all],
            ]],
        ], 11, 48, 1);
        $this->em->persist($rules);
        $this->em->flush();

        $today = new \DateTimeImmutable('today');
        $kept = [];
        foreach ([new \DateTimeImmutable('first day of last month'), new \DateTimeImmutable('first day of this month'), new \DateTimeImmutable('first day of next month')] as $first) {
            $result = $this->generator->generate($rules, $employees, $first->format('Y-m'), $kept, $first->setTime(0, 0));
            $kept = [];
            foreach ($result['shifts'] as $i => $s) {
                $shift = new Shift($s['employee'], $s['date'], $s['start'], $s['end']);
                $shift->setPost($s['post']);
                // Feuille de présence des jours passés : quelques retards et absences
                if ($s['date'] < $today) {
                    $shift->setAttendance(0 === $i % 29 ? 'absent' : (0 === $i % 11 ? 'late' : 'present'), 0 === $i % 29 ? 'Malade' : null);
                }
                $this->em->persist($kept[] = $shift);
            }
        }
    }
}
