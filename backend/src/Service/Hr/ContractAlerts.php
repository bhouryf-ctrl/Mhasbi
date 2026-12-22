<?php

namespace App\Service\Hr;

use App\Entity\Cafe;
use App\Entity\Employee;
use Doctrine\ORM\EntityManagerInterface;

/** Contrats à durée déterminée qui se terminent bientôt (ou viennent de se terminer) : à prolonger ou à arrêter. */
final class ContractAlerts
{
    public const DAYS_BEFORE = 30;

    public function __construct(private readonly EntityManagerInterface $em)
    {
    }

    /** @return list<array{employeeId: int, name: string, contractEnd: string, daysLeft: int, contractLabel: string}> */
    public function ending(Cafe $cafe, ?\DateTimeImmutable $today = null): array
    {
        $today = ($today ?? new \DateTimeImmutable('today'))->setTime(0, 0);
        $rows = $this->em->createQueryBuilder()
            ->select('e')->from(Employee::class, 'e')
            ->where('e.cafe = :cafe AND e.active = true AND e.contractEnd IS NOT NULL AND e.contractEnd <= :limit AND e.contractEnd >= :since')
            ->setParameter('cafe', $cafe)
            ->setParameter('limit', $today->modify('+'.self::DAYS_BEFORE.' days'))
            // Un contrat fini depuis plus d'un mois ne fait plus l'objet d'une alerte
            ->setParameter('since', $today->modify('-31 days'))
            ->orderBy('e.contractEnd')->getQuery()->getResult();

        return array_map(static fn (Employee $e) => [
            'employeeId' => (int) $e->getId(),
            'name' => $e->getName(),
            'contractEnd' => $e->getContractEnd()->format('Y-m-d'),
            'daysLeft' => (int) $today->diff($e->getContractEnd())->format('%r%a'),
            'contractLabel' => Employee::CONTRACTS[$e->getContractType()],
            // CDD de près de 4 ans : on ne peut plus le prolonger, il doit passer en CDI
            'cdiRequired' => 'cdd' === $e->getContractType() && null !== $e->getHiredOn()
                && $e->getContractEnd()->modify('+1 month') > $e->getHiredOn()->modify('+4 years')->modify('-1 day'),
        ], $rows);
    }
}
