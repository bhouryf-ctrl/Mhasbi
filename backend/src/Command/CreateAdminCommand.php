<?php

namespace App\Command;

use App\Entity\User;
use App\Repository\UserRepository;
use Doctrine\ORM\EntityManagerInterface;
use Symfony\Component\Console\Attribute\AsCommand;
use Symfony\Component\Console\Command\Command;
use Symfony\Component\Console\Input\InputInterface;
use Symfony\Component\Console\Input\InputOption;
use Symfony\Component\Console\Output\OutputInterface;
use Symfony\Component\Console\Style\SymfonyStyle;
use Symfony\Component\PasswordHasher\Hasher\UserPasswordHasherInterface;

/**
 * Compte administrateur de Mhasbi (back-office, sans établissement). Crée le compte, ou met à jour
 * son mot de passe s'il existe déjà : sans danger à chaque démarrage.
 */
#[AsCommand(name: 'app:admin:create', description: 'Crée ou met à jour le compte administrateur du back-office')]
final class CreateAdminCommand extends Command
{
    public function __construct(
        private readonly EntityManagerInterface $em,
        private readonly UserRepository $users,
        private readonly UserPasswordHasherInterface $hasher,
    ) {
        parent::__construct();
    }

    protected function configure(): void
    {
        $this->addOption('email', null, InputOption::VALUE_REQUIRED, 'Adresse de connexion')
            ->addOption('password', null, InputOption::VALUE_REQUIRED, 'Mot de passe (12 caractères au moins)');
    }

    protected function execute(InputInterface $input, OutputInterface $output): int
    {
        $io = new SymfonyStyle($input, $output);
        $email = mb_strtolower(trim((string) $input->getOption('email')));
        $password = (string) $input->getOption('password');
        if (false === filter_var($email, \FILTER_VALIDATE_EMAIL) || mb_strlen($password) < 12) {
            $io->error('Indiquez --email et un --password de 12 caractères au moins.');

            return Command::FAILURE;
        }
        $user = $this->users->findOneBy(['email' => $email]);
        if (null !== $user && null !== $user->getCafe()) {
            $io->error('Cette adresse est déjà le compte d\'un établissement.');

            return Command::FAILURE;
        }
        if (null === $user) {
            $user = new User($email, null);
            $this->em->persist($user);
        }
        if (!$this->hasher->isPasswordValid($user, $password)) {
            $user->setPassword($this->hasher->hashPassword($user, $password));
        }
        $this->em->flush();
        $io->success(sprintf('Administrateur prêt : %s', $email));

        return Command::SUCCESS;
    }
}
