<?php

namespace App\Command;

use App\Entity\Cafe;
use App\Service\Onboarding\CafeDefaults;
use Doctrine\ORM\EntityManagerInterface;
use Symfony\Component\Console\Attribute\AsCommand;
use Symfony\Component\Console\Command\Command;
use Symfony\Component\Console\Input\InputInterface;
use Symfony\Component\Console\Output\OutputInterface;
use Symfony\Component\Console\Style\SymfonyStyle;

/**
 * Applique les réglages de départ (CafeDefaults) aux établissements qui ne les ont pas encore.
 * Lancée à chaque démarrage : sans effet sur un établissement déjà à jour.
 */
#[AsCommand(name: 'app:cafes:defaults', description: 'Applique les réglages de départ aux établissements existants')]
final class ApplyCafeDefaultsCommand extends Command
{
    public function __construct(private readonly EntityManagerInterface $em, private readonly CafeDefaults $defaults)
    {
        parent::__construct();
    }

    protected function execute(InputInterface $input, OutputInterface $output): int
    {
        $io = new SymfonyStyle($input, $output);
        foreach ($this->em->getRepository(Cafe::class)->findAll() as $cafe) {
            $done = $this->defaults->apply($cafe);
            if ([] !== $done) {
                $io->writeln(sprintf('%s : %s', $cafe->getName(), implode(', ', $done)));
            }
        }
        $this->em->flush();

        return Command::SUCCESS;
    }
}
