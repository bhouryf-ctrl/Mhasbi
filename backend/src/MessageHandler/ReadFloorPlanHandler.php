<?php

namespace App\MessageHandler;

use App\Entity\FloorPlanImport;
use App\Message\ReadFloorPlan;
use App\Service\Billing\PhotoAllowance;
use App\Service\Reading\ReadingFailed;
use App\Service\Room\FloorPlanProposal;
use App\Service\Room\FloorPlanReading;
use App\Service\Storage\DocumentStorage;
use Doctrine\ORM\EntityManagerInterface;
use Psr\Log\LoggerInterface;
use Symfony\Component\Messenger\Attribute\AsMessageHandler;

/** Cherche les tables sur la photo du plan. Le plan de l'établissement n'est jamais touché ici. */
#[AsMessageHandler]
final class ReadFloorPlanHandler
{
    public function __construct(
        private readonly EntityManagerInterface $em,
        private readonly DocumentStorage $storage,
        private readonly FloorPlanReading $reading,
        private readonly PhotoAllowance $photos,
        private readonly LoggerInterface $logger,
    ) {
    }

    public function __invoke(ReadFloorPlan $message): void
    {
        $import = $this->em->find(FloorPlanImport::class, $message->id);
        if (null === $import || FloorPlanImport::READING !== $import->getStatus()) {
            return;
        }
        $error = $this->read($import);
        // Abandonné par le gérant pendant la lecture : on ne le rouvre pas
        $status = $this->em->getConnection()->fetchOne('SELECT status FROM floor_plan_import WHERE id = ?', [$import->getId()]);
        if (FloorPlanImport::READING !== $status) {
            return;
        }
        if (\is_string($error)) {
            $import->fail($error);
        } else {
            $import->finish($error);
        }
        $this->em->flush();
    }

    /** @return array<string, mixed>|string proposition, ou motif de l'échec */
    private function read(FloorPlanImport $import): array|string
    {
        $cafe = $import->getCafe();
        $reader = $this->reading->reader($cafe);
        if (null === $reader) {
            return 'service';
        }
        try {
            $image = $this->storage->read((string) $import->getFile());
        } catch (\Throwable $e) {
            $this->logger->error('Plan de salle {id} illisible : {reason}', ['id' => $import->getId(), 'reason' => $e->getMessage()]);

            return 'file';
        }
        if (!$this->photos->take($cafe, 1)) {
            return 'limit';
        }
        try {
            $answer = $reader->readFloorPlan($image);
        } catch (\Throwable $e) {
            $this->photos->giveBack($cafe, 1);
            $this->logger->log($e instanceof ReadingFailed ? 'warning' : 'error', 'Lecture du plan de salle {id} impossible : {reason}', ['id' => $import->getId(), 'reason' => $e->getMessage()]);

            return 'service';
        }

        return FloorPlanProposal::from($answer['width'], $answer['height'], $answer['data']) ?? 'unreadable';
    }
}
