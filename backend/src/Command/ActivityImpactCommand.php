<?php

namespace App\Command;

use App\Entity\Cafe;
use App\Entity\Reservation;
use App\Enum\BusinessType;
use App\Enum\Feature;
use App\Service\Reservations\Reservations;
use Doctrine\DBAL\Connection;
use Doctrine\ORM\EntityManagerInterface;
use Symfony\Component\Console\Attribute\AsCommand;
use Symfony\Component\Console\Command\Command;
use Symfony\Component\Console\Input\InputInterface;
use Symfony\Component\Console\Input\InputOption;
use Symfony\Component\Console\Output\OutputInterface;
use Symfony\Component\Console\Style\SymfonyStyle;

/**
 * Avant de mettre en ligne « les fonctions suivent l'activité » : qui est touché, et quelles réservations sont à venir.
 * Ne modifie rien : la base refuse toute écriture pendant la commande (transaction en lecture seule).
 */
#[AsCommand(name: 'app:activity-impact', description: 'Compte les établissements touchés par les fonctions selon l\'activité (lecture seule)')]
final class ActivityImpactCommand extends Command
{
    public function __construct(private readonly EntityManagerInterface $em, private readonly Connection $db)
    {
        parent::__construct();
    }

    protected function configure(): void
    {
        $this->addOption('contacts', null, InputOption::VALUE_NONE, 'Affiche aussi le nom et le téléphone des clients qui ont réservé');
    }

    protected function execute(InputInterface $input, OutputInterface $output): int
    {
        $this->db->beginTransaction();
        try {
            $this->db->executeStatement('SET TRANSACTION READ ONLY');
            $this->report(new SymfonyStyle($input, $output), (bool) $input->getOption('contacts'));
        } finally {
            $this->db->rollBack();
        }

        return Command::SUCCESS;
    }

    private function report(SymfonyStyle $io, bool $contacts): void
    {
        /** @var list<Cafe> $cafes */
        $cafes = $this->em->getRepository(Cafe::class)->findBy([], ['name' => 'ASC']);
        $io->title('Établissements par activité');
        $io->table(['Activité', 'Établissements', 'Fonctions qui n\'existent plus'], array_map(static fn (BusinessType $t) => [
            $t->label(),
            \count(array_filter($cafes, static fn (Cafe $c) => $t === $c->getBusinessType())),
            implode(', ', array_map(static fn (Feature $f) => $f->label($t), array_filter(Feature::cases(), static fn (Feature $f) => !$f->existsFor($t)))) ?: 'aucune',
        ], BusinessType::cases()));

        $io->title('Établissements qui perdent une fonction ouverte aujourd\'hui');
        $rows = [];
        foreach ($cafes as $cafe) {
            $lost = array_filter(Feature::cases(), static fn (Feature $f) => !$f->existsFor($cafe->getBusinessType()) && !$cafe->isClosedByEditor($f)
                && $cafe->isPlanActive() && $cafe->getPlan()->includes($f, $cafe->getBusinessType()));
            if ([] === $lost) {
                continue;
            }
            $id = $cafe->getId();
            $rows[] = [
                $id, $cafe->getName(), $cafe->getBusinessType()->label(),
                implode(', ', array_map(static fn (Feature $f) => $f->label($cafe->getBusinessType()), $lost)),
                (int) $this->db->fetchOne('SELECT COUNT(*) FROM reservation WHERE cafe_id = ?', [$id]),
                (int) $this->db->fetchOne('SELECT COUNT(*) FROM dining_table WHERE cafe_id = ?', [$id]),
                // Un nom qui dit « salon de thé » : l'activité a peut-être été mal choisie à l'inscription
                BusinessType::Cafe === $cafe->getBusinessType() && 1 === preg_match('/salon|\bth[ée]s?\b|restau|p[âa]tiss/iu', $cafe->getName()) ? 'Activité à vérifier' : '',
            ];
        }
        [] === $rows ? $io->success('Aucun.') : $io->table(['N°', 'Établissement', 'Activité', 'Fonctions retirées', 'Réservations gardées', 'Tables gardées', 'Remarque'], $rows);
        $io->text(sprintf('Total : %d établissement(s) sur %d. Aucune donnée n\'est effacée.', \count($rows), \count($cafes)));

        $io->title('Réservations à venir dans ces activités');
        $upcoming = array_filter(
            $this->em->createQuery('SELECT r FROM '.Reservation::class.' r WHERE r.startsAt > :now AND r.status IN (:open) ORDER BY r.startsAt ASC')
                ->setParameters(['now' => Reservations::now(), 'open' => [Reservation::PENDING, Reservation::CONFIRMED]])->getResult(),
            static fn (Reservation $r) => !Feature::Reservations->existsFor($r->getCafe()->getBusinessType()),
        );
        if ([] === $upcoming) {
            $io->success('Aucune.');

            return;
        }
        $io->table(['Établissement', 'Date', 'Personnes', 'État', ...($contacts ? ['Client', 'Téléphone'] : [])], array_map(static fn (Reservation $r) => [
            $r->getCafe()->getName(), $r->getStartsAt()->format('d/m/Y H:i'), $r->getPartySize(), $r->getStatusLabel(),
            ...($contacts ? [$r->getCustomerName(), $r->getPhone()] : []),
        ], array_values($upcoming)));
        $io->note(sprintf('%d réservation(s) à venir : prévenez ces établissements, ou changez leur activité dans le back-office, avant la mise en ligne.%s',
            \count($upcoming), $contacts ? '' : ' Ajoutez --contacts pour voir le nom et le téléphone des clients.'));
    }
}
