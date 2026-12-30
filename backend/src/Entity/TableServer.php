<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/**
 * Serveur d'une table pour un service (matin, après-midi, soir) : une table peut changer de serveur le soir.
 * L'affectation reste d'un jour à l'autre, mais ne compte que si la personne travaille (voir Service\Room\TableServers).
 */
#[ORM\Entity]
#[ORM\UniqueConstraint(name: 'table_server_service', columns: ['dining_table_id', 'service'])]
class TableServer
{
    /** Affectation d'avant les services : vaut pour toute la journée, tant qu'aucun service n'a la sienne */
    public const ALL_DAY = 'any';

    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private DiningTable $diningTable;

    /** morning, afternoon, evening (genres des services du planning) ou ALL_DAY */
    #[ORM\Column(length: 10)]
    private string $service;

    /** null : le gérant a laissé la table sans serveur à ce service */
    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?Employee $employee = null;

    /** Jour de l'affectation : une personne pas prévue au planning (remplaçant) ne la garde que ce jour-là */
    #[ORM\Column(type: 'date_immutable', nullable: true)]
    private ?\DateTimeImmutable $assignedOn = null;

    public function __construct(DiningTable $diningTable, string $service)
    {
        $this->diningTable = $diningTable;
        $this->service = $service;
    }

    public function getDiningTable(): DiningTable { return $this->diningTable; }
    public function getService(): string { return $this->service; }
    public function getAssignedOn(): ?\DateTimeImmutable { return $this->assignedOn; }

    /** Parti de l'équipe : la table n'a plus de serveur. */
    public function getEmployee(): ?Employee
    {
        return $this->employee?->isActive() ? $this->employee : null;
    }

    public function assign(?Employee $employee, \DateTimeImmutable $day): void
    {
        $this->employee = $employee;
        $this->assignedOn = $day;
    }
}
