<?php

namespace App\Command;

use App\Entity\Employee;
use App\Entity\User;
use App\Enum\AccountRole;
use App\Repository\UserRepository;
use Doctrine\ORM\EntityManagerInterface;
use Symfony\Component\Console\Attribute\AsCommand;
use Symfony\Component\Console\Command\Command;
use Symfony\Component\Console\Input\ArrayInput;
use Symfony\Component\Console\Input\InputInterface;
use Symfony\Component\Console\Input\InputOption;
use Symfony\Component\Console\Output\OutputInterface;
use Symfony\Component\Console\Style\SymfonyStyle;
use Symfony\Component\HttpFoundation\File\UploadedFile;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\HttpKernel\HttpKernelInterface;
use Symfony\Component\PasswordHasher\Hasher\UserPasswordHasherInterface;
use Symfony\Component\Security\Core\Authentication\Token\Storage\TokenStorageInterface;

/**
 * Démo complète pour une simulation de A à Z : un restaurant avec une année de données (app:demo:year),
 * puis une journée en cours jouée comme dans l'application, compte par compte (serveur, caisse, gérant,
 * propriétaire) : tables et commandes, caisse, réservations, demandes RH, avance, pourboires, partenaire,
 * objectif du jour, dépenses avec et sans facture, perte de stock. Données fictives.
 */
#[AsCommand(name: 'app:demo:complete', description: 'Crée le restaurant de démonstration complet (une année + une journée en cours sur toutes les fonctions)')]
final class CompleteDemoCommand extends Command
{
    private const PNG = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';

    private string $password = '';
    /** @var list<string> */
    private array $missed = [];

    public function __construct(
        private readonly HttpKernelInterface $kernel,
        private readonly UserRepository $users,
        private readonly EntityManagerInterface $em,
        private readonly UserPasswordHasherInterface $hasher,
        private readonly TokenStorageInterface $tokens,
    ) {
        parent::__construct();
    }

    protected function configure(): void
    {
        $this
            ->addOption('for', null, InputOption::VALUE_REQUIRED, 'Identifiant des comptes', 'demo')
            ->addOption('cafe', null, InputOption::VALUE_REQUIRED, 'Nom du restaurant', 'Resto Démo Complet')
            ->addOption('password', null, InputOption::VALUE_REQUIRED, 'Mot de passe de tous les comptes')
            ->addOption('if-missing', null, InputOption::VALUE_NONE, 'Ne rien faire si la démo existe déjà');
    }

    protected function execute(InputInterface $input, OutputInterface $output): int
    {
        $io = new SymfonyStyle($input, $output);
        $for = (string) $input->getOption('for');
        $this->password = (string) $input->getOption('password');
        if (!preg_match('/^[a-z][a-z0-9-]{1,30}$/', $for) || \strlen($this->password) < 8) {
            $io->error('--for (minuscules) et --password (8 caractères au moins) sont attendus.');

            return Command::INVALID;
        }
        $waiterEmail = "$for.serveur@mhasbi.test";
        if ($input->getOption('if-missing') && null !== $this->users->findOneBy(['email' => $waiterEmail])) {
            $io->note('Démo complète déjà présente.');

            return Command::SUCCESS;
        }

        // 1. Une année de restaurant : carte, ventes, achats, charges, équipe, paie, planning
        $year = $this->getApplication()?->find('app:demo:year');
        $code = $year?->run(new ArrayInput(['--for' => $for, '--type' => 'restaurant', '--cafe' => (string) $input->getOption('cafe'), '--password' => $this->password]), $output);
        if (Command::SUCCESS !== $code) {
            $io->error('L\'année de démonstration n\'a pas pu être créée.');

            return Command::FAILURE;
        }
        $this->em->clear();
        $owner = $this->users->findOneBy(['email' => "$for@mhasbi.test"]) ?? throw new \RuntimeException('Propriétaire introuvable');
        $cafe = $owner->getCafe();

        // 2. Deux comptes de plus : un serveur et un cuisinier, reliés à leur fiche
        $employees = [];
        foreach ($this->em->getRepository(Employee::class)->findBy(['cafe' => $cafe]) as $e) {
            $employees[$e->getName()] = $e;
        }
        foreach ([[$waiterEmail, 'Aymen (serveur)', 'Aymen Jlassi'], ["$for.cuisine@mhasbi.test", 'Sonia (cuisine)', 'Sonia Khelifi']] as [$email, $name, $employee]) {
            $user = (new User($email, $cafe, AccountRole::Employee))->setName($name);
            $user->setPassword($this->hasher->hashPassword($user, $this->password));
            if (isset($employees[$employee])) {
                $user->setEmployee($employees[$employee]);
            }
            $this->em->persist($user);
        }
        $this->em->flush();

        $today = (new \DateTimeImmutable('now', new \DateTimeZone('Africa/Tunis')));
        $at = static fn (string $modify, string $time) => $today->modify($modify)->format('Y-m-d').'T'.$time;

        // 3. Le propriétaire règle la salle : tables, commandes à table et caisse, réservations en ligne
        $boss = $this->login("$for@mhasbi.test");
        $this->call($boss, 'PATCH', '/api/settings', ['salesMode' => 'room', 'legalForm' => 'company']);
        $this->call($boss, 'PUT', '/api/tables', ['count' => 12]);
        $tables = $this->call($boss, 'GET', '/api/tables')['tables'] ?? [];
        if ([] !== $tables) {
            $this->call($boss, 'PUT', '/api/tables/layout', ['tables' => array_map(static fn ($t, $i) => ['id' => $t['id'], 'x' => null, 'y' => null, 'seats' => $i < 8 ? 4 : 6], $tables, array_keys($tables))]);
        }
        $this->call($boss, 'PUT', '/api/reservations/settings', ['online' => true, 'maxCovers' => 60, 'openFrom' => '12:00', 'openTo' => '23:00', 'autoReminders' => true]);
        $articles = [];
        foreach ($this->call($boss, 'GET', '/api/articles') as $a) {
            $articles[$a['name']] = $a['id'];
        }
        $line = static fn (string $name, int $quantity) => isset($articles[$name]) ? ['articleId' => $articles[$name], 'quantity' => $quantity] : null;
        $lines = static fn (array $l) => array_values(array_filter($l));

        // Partenaire (remise pour les salariés d'une entreprise voisine) et objectif du jour pour l'équipe
        $this->call($boss, 'POST', '/api/partners', ['name' => 'Banque du Lac', 'code' => 'LAC15', 'discountType' => 'percent', 'discountValue' => 15]);
        $this->call($boss, 'PUT', '/api/team-goals', ['period' => 'day', 'date' => $today->format('Y-m-d'), 'items' => array_values(array_filter([
            isset($articles['Couscous à l\'agneau']) ? ['name' => 'Couscous à l\'agneau', 'target' => 20] : null,
            isset($articles['Brik au thon']) ? ['name' => 'Brik au thon', 'target' => 30] : null,
        ])), 'note' => 'On pousse le couscous ce soir !']);

        // 4. Réservations : ce soir (avec table), demain un grand groupe sur deux tables réunies, une demande en ligne à confirmer
        $tonight = $this->call($boss, 'POST', '/api/reservations', ['name' => 'Famille Ben Salah', 'phone' => '22 345 678', 'partySize' => 4, 'startsAt' => $at('+0 day', '20:30'), 'note' => 'Anniversaire', 'tableId' => $tables[0]['id'] ?? null]);
        $group = $this->call($boss, 'POST', '/api/reservations', ['name' => 'Société Medina', 'phone' => '71 222 333', 'partySize' => 10, 'startsAt' => $at('+1 day', '13:00'), 'note' => 'Repas d\'équipe']);
        if (isset($group['id'], $tables[8], $tables[9])) {
            $this->call($boss, 'POST', '/api/reservations/'.$group['id'].'/table', ['tableIds' => [$tables[8]['id'], $tables[9]['id']]]);
        }
        $this->call($boss, 'POST', '/api/reservations', ['name' => 'M. Gharbi', 'phone' => '98 765 432', 'partySize' => 2, 'startsAt' => $at('+2 days', '21:00')]);
        $book = $this->call($boss, 'GET', '/api/reservations');
        $menuPath = (string) parse_url((string) ($book['onlineUrl'] ?? ''), \PHP_URL_PATH);
        if ('' !== $menuPath) {
            $token = explode('/', $menuPath)[2] ?? '';
            $this->call(null, 'POST', '/menu/'.$token.'/reservations', ['name' => 'Leila M.', 'phone' => '55 123 456', 'partySize' => 3, 'startsAt' => $at('+1 day', '20:00'), 'note' => 'Près de la fenêtre si possible']);
        }

        // 5. Le serveur prend les commandes : une table payée, une payée en deux, une encore ouverte ; un moyen de paiement changé
        $waiter = $this->login($waiterEmail);
        if (\count($tables) >= 4) {
            $o1 = $this->call($waiter, 'POST', '/api/orders', ['tableId' => $tables[1]['id'], 'lines' => $lines([$line('Brik au thon', 2), $line('Couscous à l\'agneau', 2), $line('Eau 1,5 L', 1)]), 'clientRef' => 'demo-1']);
            if (isset($o1['id'])) {
                $this->call($waiter, 'POST', '/api/orders/'.$o1['id'].'/served', ['payment' => 'cash']);
                // Le client paie finalement par carte : le changement est gardé et montré à la clôture
                $this->call($waiter, 'POST', '/api/orders/'.$o1['id'].'/payment', ['payment' => 'card']);
            }
            $this->call($waiter, 'POST', '/api/orders', ['tableId' => $tables[2]['id'], 'lines' => $lines([$line('Salade tunisienne', 2), $line('Poisson grillé', 2)]), 'clientRef' => 'demo-2']);
            $this->call($waiter, 'POST', '/api/orders', ['tableId' => $tables[2]['id'], 'lines' => $lines([$line('Salade de fruits', 2)]), 'note' => 'Desserts', 'clientRef' => 'demo-3']);
            $bill = $this->call($waiter, 'GET', '/api/tables/'.$tables[2]['id'].'/bill');
            if (($bill['total'] ?? 0) > 0) {
                $half = intdiv((int) $bill['total'], 2);
                $this->call($waiter, 'POST', '/api/tables/'.$tables[2]['id'].'/bill', ['payments' => [['method' => 'cash', 'amount' => $half], ['method' => 'card', 'amount' => (int) $bill['total'] - $half]]]);
            }
            // Table encore à table : l'addition attend
            $this->call($waiter, 'POST', '/api/orders', ['tableId' => $tables[3]['id'], 'lines' => $lines([$line('Ojja', 1), $line('Escalope grillée', 1), $line('Lablabi', 1)]), 'clientRef' => 'demo-4']);
        }
        // Le serveur demande une avance et un document
        $this->call($waiter, 'POST', '/api/staff-requests', ['kind' => 'advance', 'amount' => 200, 'note' => 'Rentrée scolaire']);
        // La cuisinière envoie son certificat médical (photo)
        $cook = $this->login("$for.cuisine@mhasbi.test");
        $this->upload($cook, '/api/staff-requests', 'pages', ['kind' => 'sick', 'startDate' => $today->modify('-1 day')->format('Y-m-d'), 'endDate' => $today->format('Y-m-d'), 'note' => 'Grippe']);

        // 6. La caisse : ventes au comptoir, dont une avec la remise partenaire ; une demande de congé
        $cashier = $this->login("$for.salarie@mhasbi.test");
        $this->call($cashier, 'POST', '/api/till/sell', ['lines' => $lines([$line('Brik au thon', 2), $line('Eau 0,5 L', 2)]), 'payment' => 'cash']);
        $this->call($cashier, 'POST', '/api/till/sell', ['lines' => $lines([$line('Escalope grillée', 1)]), 'payment' => 'card']);
        $this->call($cashier, 'POST', '/api/partners/apply', ['code' => 'LAC15', 'lines' => $lines([$line('Couscous au poisson', 1)])]);
        $leave = $this->call($cashier, 'POST', '/api/staff-requests', ['kind' => 'leave', 'startDate' => $today->modify('+10 days')->format('Y-m-d'), 'endDate' => $today->modify('+12 days')->format('Y-m-d'), 'note' => 'Mariage de ma sœur']);

        // La cuisine demande aussi une absence non payée
        $this->call($cook, 'POST', '/api/staff-requests', ['kind' => 'unpaid', 'startDate' => $today->modify('+5 days')->format('Y-m-d'), 'endDate' => $today->modify('+5 days')->format('Y-m-d'), 'note' => 'Rendez-vous administratif']);

        // 7. Le gérant donne son avis sur le congé ; une casse ; les pourboires d'hier partagés
        $manager = $this->login("$for.gerant@mhasbi.test");
        if (isset($leave['id'])) {
            $this->call($manager, 'PUT', '/api/staff-requests/'.$leave['id'].'/review', ['opinion' => 'approved', 'note' => 'D\'accord, je réorganise le planning']);
        }
        $this->call($manager, 'POST', '/api/tips', ['date' => $today->modify('-1 day')->format('Y-m-d'), 'amount' => 85, 'method' => 'hours', 'note' => 'Pourboires de la soirée']);
        $stock = $this->call($manager, 'GET', '/api/stock');
        foreach (\is_array($stock) ? $stock : [] as $p) {
            if (\is_array($p) && 'Huile d\'olive' === ($p['name'] ?? null)) {
                $this->call($manager, 'POST', '/api/stock/'.$p['id'].'/losses', ['quantity' => 500, 'reason' => 'Bidon renversé en cuisine']);
            }
        }

        // 8. Le propriétaire : une dépense avec facture et matricule (TVA déduite), une sans (TVA non déduite)
        $categories = [];
        foreach ($this->call($boss, 'GET', '/api/expense-categories') as $c) {
            if (\is_array($c) && isset($c['name'], $c['id'])) {
                $categories[$c['name']] = $c['id'];
            }
        }
        $category = $categories['Entretien et réparations'] ?? null;
        if (null !== $category) {
            $proved = $this->call($boss, 'POST', '/api/expenses', ['categoryId' => $category, 'label' => 'Réparation de la chambre froide', 'date' => $today->format('Y-m-d'), 'amountExclTax' => 420_000, 'vat' => 79_800,
                'supplierName' => 'Froid Service', 'supplierTaxId' => '1234567A/M/A/000', 'paymentMethod' => 'transfer', 'paidOn' => $today->format('Y-m-d')]);
            if (isset($proved['id'])) {
                $this->upload($boss, '/api/expenses/'.$proved['id'].'/receipt', 'receipt');
            }
            $this->call($boss, 'POST', '/api/expenses', ['categoryId' => $category, 'label' => 'Petit matériel de cuisine', 'date' => $today->format('Y-m-d'), 'amountExclTax' => 60_000, 'vat' => 11_400, 'paymentMethod' => 'cash', 'paidOn' => $today->format('Y-m-d')]);
        }

        $io->success(sprintf('Démo complète prête : %s@, %s.gerant@, %s.salarie@ (caisse), %s.serveur@, %s.cuisine@mhasbi.test.', $for, $for, $for, $for, $for));
        if ([] !== $this->missed) {
            $io->warning("Étapes non jouées :\n- ".implode("\n- ", $this->missed));
        }

        return Command::SUCCESS;
    }

    private function login(string $email): ?string
    {
        $data = $this->call(null, 'POST', '/api/login', ['email' => $email, 'password' => $this->password]);

        return \is_string($data['token'] ?? null) ? $data['token'] : null;
    }

    /** Requête dans l'application, comme depuis l'écran ; un échec est noté sans arrêter la démo. */
    private function call(?string $token, string $method, string $uri, ?array $body = null): array
    {
        $server = ['CONTENT_TYPE' => 'application/json', 'REMOTE_ADDR' => '127.0.0.1', 'HTTP_ACCEPT' => 'application/json'];
        if (null !== $token) {
            $server['HTTP_AUTHORIZATION'] = 'Bearer '.$token;
        }

        return $this->send(Request::create($uri, $method, [], [], [], $server, null === $body ? null : json_encode($body)), "$method $uri");
    }

    private function upload(?string $token, string $uri, string $field, array $fields = []): array
    {
        $path = tempnam(sys_get_temp_dir(), 'demo');
        file_put_contents($path, base64_decode(self::PNG, true));
        $server = ['REMOTE_ADDR' => '127.0.0.1', 'HTTP_ACCEPT' => 'application/json'];
        if (null !== $token) {
            $server['HTTP_AUTHORIZATION'] = 'Bearer '.$token;
        }

        $file = new UploadedFile($path, 'photo.png', 'image/png', null, true);

        return $this->send(Request::create($uri, 'POST', $fields, [], [$field => 'pages' === $field ? [$file] : $file], $server), "POST $uri");
    }

    private function send(Request $request, string $label): array
    {
        try {
            $response = $this->kernel->handle($request, HttpKernelInterface::MAIN_REQUEST, false);
        } catch (\Throwable $e) {
            $this->missed[] = $label.' : '.$e->getMessage();

            return [];
        } finally {
            $this->tokens->setToken(null);
        }
        $data = json_decode((string) $response->getContent(), true);
        if ($response->getStatusCode() >= 400) {
            $this->missed[] = sprintf('%s (%d) %s', $label, $response->getStatusCode(), mb_substr(json_encode($data['errors'] ?? $data, \JSON_UNESCAPED_UNICODE) ?: '', 0, 200));
        }

        return \is_array($data) ? $data : [];
    }
}
