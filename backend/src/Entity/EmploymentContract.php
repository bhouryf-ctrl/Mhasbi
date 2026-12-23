<?php

namespace App\Entity;

use Doctrine\DBAL\Types\Types;
use Doctrine\ORM\Mapping as ORM;

/**
 * Contrat de travail préparé dans Mhasbi : gardé dans le dossier du salarié pour être relu ou réimprimé.
 * Les champs du formulaire sont gardés sans les données de carte d'identité (numéro, date et lieu de délivrance) :
 * à la réimpression, ces lignes restent à compléter à la main.
 */
#[ORM\Entity]
#[ORM\Index(columns: ['cafe_id', 'start_date'])]
class EmploymentContract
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

    /** cdi ou cdd */
    #[ORM\Column(length: 10)]
    private string $type;

    #[ORM\Column(type: Types::DATE_IMMUTABLE)]
    private \DateTimeImmutable $startDate;

    #[ORM\Column(type: Types::DATE_IMMUTABLE, nullable: true)]
    private ?\DateTimeImmutable $endDate;

    /** Poste écrit dans le contrat */
    #[ORM\Column(length: 80, nullable: true)]
    private ?string $job;

    /** Salaire mensuel écrit dans le contrat, en millimes */
    #[ORM\Column]
    private int $salary;

    /** fr ou ar */
    #[ORM\Column(length: 2)]
    private string $language;

    /** Champs du formulaire, sans les données de carte d'identité */
    #[ORM\Column(type: Types::JSON)]
    private array $data;

    #[ORM\Column]
    private \DateTimeImmutable $createdAt;

    /** @param array<string, mixed> $data */
    public function __construct(Employee $employee, string $type, \DateTimeImmutable $startDate, ?\DateTimeImmutable $endDate, ?string $job, int $salary, string $language, array $data)
    {
        $this->cafe = $employee->getCafe();
        $this->employee = $employee;
        $this->type = $type;
        $this->startDate = $startDate;
        $this->endDate = $endDate;
        $this->job = $job;
        $this->salary = $salary;
        $this->language = $language;
        $this->data = self::withoutIdCard($data);
        $this->createdAt = new \DateTimeImmutable();
    }

    /**
     * Retire tout ce qui vient de la carte d'identité : employeeCin, employeeCinDate, employeeCinPlace, etc.
     *
     * @param array<string, mixed> $data
     *
     * @return array<string, mixed>
     */
    public static function withoutIdCard(array $data): array
    {
        return array_filter($data, static fn ($key) => !str_contains((string) $key, 'Cin'), \ARRAY_FILTER_USE_KEY);
    }

    public function getId(): ?int { return $this->id; }
    public function getCafe(): Cafe { return $this->cafe; }
    public function getEmployee(): Employee { return $this->employee; }
    public function getType(): string { return $this->type; }
    public function getStartDate(): \DateTimeImmutable { return $this->startDate; }
    public function getEndDate(): ?\DateTimeImmutable { return $this->endDate; }
    public function getJob(): ?string { return $this->job; }
    public function getSalary(): int { return $this->salary; }
    public function getLanguage(): string { return $this->language; }
    /** @return array<string, mixed> */
    public function getData(): array { return $this->data; }
    public function getCreatedAt(): \DateTimeImmutable { return $this->createdAt; }
}
