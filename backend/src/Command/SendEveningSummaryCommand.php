<?php

namespace App\Command;

use App\Entity\User;
use App\Service\Summary\DailySummary;
use Doctrine\ORM\EntityManagerInterface;
use Symfony\Component\Console\Attribute\AsCommand;
use Symfony\Component\Console\Command\Command;
use Symfony\Component\Console\Input\InputInterface;
use Symfony\Component\Console\Input\InputOption;
use Symfony\Component\Console\Output\OutputInterface;
use Symfony\Component\Console\Style\SymfonyStyle;
use Symfony\Component\Mailer\MailerInterface;
use Symfony\Component\Mime\Email;

/**
 * Résumé du soir.
 *  --due : envoie aux établissements dont l'heure réglée est atteinte (WhatsApp, e-mail, app), une fois par jour ;
 *          lancé chaque minute par deploy/start.sh (ou par une tâche planifiée : * * * * * php bin/console app:summary:send --due).
 *  sans --due : envoie tout de suite par e-mail aux comptes qui l'ont demandé (ancien fonctionnement).
 */
#[AsCommand(name: 'app:summary:send', description: 'Envoie le résumé du soir par e-mail')]
final class SendEveningSummaryCommand extends Command
{
    public function __construct(
        private readonly EntityManagerInterface $em,
        private readonly DailySummary $summary,
        private readonly MailerInterface $mailer,
        private readonly \App\Service\Summary\EveningSender $sender,
    ) {
        parent::__construct();
    }

    protected function configure(): void
    {
        $this->addOption('date', null, InputOption::VALUE_REQUIRED, 'Journée résumée (AAAA-MM-JJ), aujourd\'hui par défaut')
            ->addOption('dry-run', null, InputOption::VALUE_NONE, 'Affiche les résumés sans les envoyer')
            ->addOption('due', null, InputOption::VALUE_NONE, 'Envoie aux établissements dont l\'heure du résumé est atteinte, une fois par jour');
    }

    protected function execute(InputInterface $input, OutputInterface $output): int
    {
        $io = new SymfonyStyle($input, $output);
        if ($input->getOption('due')) {
            foreach ($this->sender->sendDue(new \DateTimeImmutable()) as $done) {
                $io->writeln(sprintf('%s : %s', $done['cafe'], implode(', ', array_map(static fn ($c) => $c['channel'].' '.$c['status'], $done['channels']))));
            }

            return Command::SUCCESS;
        }
        $date = $input->getOption('date');
        $day = null === $date ? new \DateTimeImmutable('today') : \DateTimeImmutable::createFromFormat('!Y-m-d', $date);
        if (false === $day) {
            $io->error('Date attendue au format AAAA-MM-JJ.');

            return Command::INVALID;
        }

        /** @var list<User> $recipients */
        $recipients = $this->em->createQuery('SELECT u, c FROM App\Entity\User u JOIN u.cafe c WHERE u.eveningSummary = true AND u.active = true ORDER BY c.id')->getResult();
        $byCafe = [];
        foreach ($recipients as $user) {
            $byCafe[$user->getCafe()->getId()][] = $user;
        }

        $sent = 0;
        foreach ($byCafe as $users) {
            $summary = $this->summary->build($users[0]->getCafe(), $day);
            $subject = sprintf('%s – résumé du %s', $summary['cafe'], DailySummary::longDate($day));
            if ($input->getOption('dry-run')) {
                $io->section($subject.' → '.implode(', ', array_map(static fn (User $u) => $u->getEmail(), $users)));
                $io->writeln($summary['text']);
                continue;
            }
            foreach ($users as $user) {
                $this->mailer->send((new Email())->to($user->getEmail())->subject($subject)->text($summary['text']."\n\n—\nMhasbi · vous pouvez arrêter ce résumé dans Réglages › Mon compte."));
                ++$sent;
            }
        }
        $io->success(sprintf('%d résumé(s) envoyé(s) pour %d établissement(s).', $sent, \count($byCafe)));

        return Command::SUCCESS;
    }
}
