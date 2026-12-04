<?php

namespace App\Command;

use App\Repository\UserRepository;
use App\Service\Onboarding\CafeOnboarding;
use Symfony\Component\Console\Attribute\AsCommand;
use Symfony\Component\Console\Command\Command;
use Symfony\Component\Console\Input\InputArgument;
use Symfony\Component\Console\Input\InputInterface;
use Symfony\Component\Console\Output\OutputInterface;
use Symfony\Component\Console\Style\SymfonyStyle;

#[AsCommand(name: 'app:cafe:create', description: 'Crée un café, son gérant et les recettes types')]
final class CreateCafeCommand extends Command
{
    public function __construct(
        private readonly CafeOnboarding $onboarding,
        private readonly UserRepository $users,
    ) {
        parent::__construct();
    }

    protected function configure(): void
    {
        $this
            ->addArgument('name', InputArgument::REQUIRED, 'Nom du café')
            ->addArgument('email', InputArgument::REQUIRED, 'E-mail du gérant');
    }

    protected function execute(InputInterface $input, OutputInterface $output): int
    {
        $io = new SymfonyStyle($input, $output);
        $email = (string) $input->getArgument('email');
        if (null !== $this->users->findOneBy(['email' => mb_strtolower($email)])) {
            $io->error('Un compte existe déjà avec cet e-mail.');

            return Command::FAILURE;
        }
        $password = $io->askHidden('Mot de passe du gérant (12 caractères minimum)', static function (?string $value): string {
            if (null === $value || mb_strlen($value) < 12) {
                throw new \RuntimeException('Le mot de passe doit faire au moins 12 caractères.');
            }

            return $value;
        });

        $manager = $this->onboarding->create((string) $input->getArgument('name'), $email, $password);
        $io->success(sprintf('Café « %s » créé ; menu public : /menu/%s', $manager->getCafe()->getName(), $manager->getCafe()->getMenuToken()));

        return Command::SUCCESS;
    }
}
