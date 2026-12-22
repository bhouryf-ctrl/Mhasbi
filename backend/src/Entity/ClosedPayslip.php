<?php

namespace App\Entity;

use Doctrine\DBAL\Types\Types;
use Doctrine\ORM\Mapping as ORM;

/** Bulletin figé à la clôture du mois : il ne change plus, même si la fiche ou le planning changent ensuite. */
#[ORM\Entity]
#[ORM\UniqueConstraint(columns: ['employee_id', 'month'])]
#[ORM\Index(columns: ['cafe_id', 'month'])]
class ClosedPayslip
{
    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Cafe $cafe;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Employee $employee;

    /** AAAA-MM */
    #[ORM\Column(length: 7)]
    private string $month;

    /** @var array<string, mixed> le bulletin tel qu'il a été remis */
    #[ORM\Column(type: Types::JSON)]
    private array $data;

    #[ORM\Column]
    private \DateTimeImmutable $closedAt;

    #[ORM\Column(length: 120, nullable: true)]
    private ?string $closedBy;

    /** @param array<string, mixed> $data */
    public function __construct(Employee $employee, string $month, array $data, ?string $closedBy)
    {
        $this->cafe = $employee->getCafe();
        $this->employee = $employee;
        $this->month = $month;
        $this->data = $data;
        $this->closedAt = new \DateTimeImmutable();
        $this->closedBy = null === $closedBy ? null : mb_substr($closedBy, 0, 120);
    }

    public function getId(): ?int { return $this->id; }
    public function getEmployee(): Employee { return $this->employee; }
    public function getMonth(): string { return $this->month; }
    /** @return array<string, mixed> */
    public function getData(): array { return $this->data; }
    public function getClosedAt(): \DateTimeImmutable { return $this->closedAt; }
    public function getClosedBy(): ?string { return $this->closedBy; }
}
