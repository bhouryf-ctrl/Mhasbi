<?php

namespace App\Service\Room;

use App\Entity\Cafe;
use App\Entity\FloorPlanImport;
use App\Entity\PlatformSetting;
use App\Enum\Feature;
use App\Service\Reading\DocumentReader;
use App\Service\Reading\FloorPlanReader;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Lecture du plan en photo : ouverte par l'éditeur dans le back-office (éteinte au départ), et seulement si un
 * service de lecture est branché et que la formule comprend la lecture des photos.
 */
final class FloorPlanReading
{
    /** Lectures de plan par établissement et par mois : un plan se lit une fois, avec quelques essais */
    public const PER_MONTH = 5;

    public function __construct(private readonly EntityManagerInterface $em, private readonly DocumentReader $reader)
    {
    }

    public function isOn(): bool
    {
        return '1' === $this->em->find(PlatformSetting::class, PlatformSetting::FLOOR_PLAN_READING)?->getValue();
    }

    public function turn(bool $on): void
    {
        $setting = $this->em->find(PlatformSetting::class, PlatformSetting::FLOOR_PLAN_READING);
        if (null === $setting) {
            $this->em->persist(new PlatformSetting(PlatformSetting::FLOOR_PLAN_READING, $on ? '1' : '0'));
        } else {
            $setting->setValue($on ? '1' : '0');
        }
    }

    /** Un service sait lire les plans (clé d'IA présente sur le serveur) */
    public function isConnected(): bool
    {
        return $this->reader instanceof FloorPlanReader;
    }

    public function reader(Cafe $cafe): ?FloorPlanReader
    {
        return $this->isOn() && $cafe->hasFeature(Feature::PhotoReading) && $this->reader instanceof FloorPlanReader ? $this->reader : null;
    }

    public function leftThisMonth(Cafe $cafe): int
    {
        $used = (int) $this->em->createQuery('SELECT COUNT(i.id) FROM App\Entity\FloorPlanImport i WHERE i.cafe = :cafe AND i.createdAt >= :from AND (i.error IS NULL OR i.error = \'unreadable\')')
            ->setParameters(['cafe' => $cafe, 'from' => new \DateTimeImmutable('first day of this month midnight')])->getSingleScalarResult();

        return max(0, self::PER_MONTH - $used);
    }
}
