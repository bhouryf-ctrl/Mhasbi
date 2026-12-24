<?php

namespace App\Command;

use App\Entity\Cafe;
use App\Service\Reservations\Reservations;
use App\Service\Summary\WhatsAppClient;
use Doctrine\ORM\EntityManagerInterface;
use Symfony\Component\Console\Attribute\AsCommand;
use Symfony\Component\Console\Command\Command;
use Symfony\Component\Console\Input\InputInterface;
use Symfony\Component\Console\Output\OutputInterface;
use Symfony\Component\DependencyInjection\Attribute\Autowire;

/**
 * Rappels de réservation envoyés tout seuls (notification au client, WhatsApp si un modèle de rappel est réglé),
 * environ 3 heures avant l'heure. Lancé chaque minute par deploy/start.sh ; un rappel par réservation.
 */
#[AsCommand(name: 'app:reservations:remind', description: 'Envoie les rappels de réservation qui sont dus')]
final class SendReservationRemindersCommand extends Command
{
    public function __construct(
        private readonly EntityManagerInterface $em,
        private readonly Reservations $reservations,
        private readonly WhatsAppClient $whatsApp,
        #[Autowire(env: 'PUBLIC_BASE_URL')] private readonly string $baseUrl,
    ) {
        parent::__construct();
    }

    protected function execute(InputInterface $input, OutputInterface $output): int
    {
        $ids = $this->em->createQuery('SELECT DISTINCT IDENTITY(r.cafe) FROM App\Entity\Reservation r WHERE r.status = :status AND r.remindedAt IS NULL AND r.startsAt > :now AND r.startsAt <= :until')
            ->setParameters(['status' => \App\Entity\Reservation::CONFIRMED, 'now' => Reservations::now(), 'until' => Reservations::now()->modify('+3 hours')])->getSingleColumnResult();
        foreach ($ids as $id) {
            $cafe = $this->em->find(Cafe::class, $id);
            if (null === $cafe) {
                continue;
            }
            $sent = $this->reservations->sendAutomaticReminders($cafe, $this->baseUrl, $this->whatsApp);
            if ($sent > 0) {
                $output->writeln(sprintf('%s : %d rappel(s)', $cafe->getName(), $sent));
            }
        }

        return Command::SUCCESS;
    }
}
