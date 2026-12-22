<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/**
 * Demande d'un membre de l'équipe : congé, congé sans solde, arrêt maladie, ou simple document
 * (photo ou PDF joints). Pour un employé, le gérant donne d'abord son avis ; le propriétaire décide ensuite.
 * Les journées acceptées passent dans le bulletin de paie du mois.
 */
#[ORM\Entity]
#[ORM\Index(columns: ['cafe_id', 'status'])]
class StaffRequest
{
    public const LEAVE = 'leave';
    public const UNPAID = 'unpaid';
    public const SICK = 'sick';
    public const DOCUMENT = 'document';
    public const ADVANCE = 'advance';
    public const KINDS = [self::LEAVE => 'Congé', self::UNPAID => 'Congé sans solde', self::SICK => 'Arrêt maladie', self::DOCUMENT => 'Document', self::ADVANCE => 'Avance sur salaire'];

    public const PENDING = 'pending';
    public const APPROVED = 'approved';
    public const REFUSED = 'refused';
    public const CANCELLED = 'cancelled';
    public const STATUSES = [self::PENDING => 'En attente', self::APPROVED => 'Acceptée', self::REFUSED => 'Refusée', self::CANCELLED => 'Annulée'];

    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Cafe $cafe;

    /** Compte qui a envoyé la demande (ou qui l'a saisie pour la personne). */
    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?User $author;

    /** Salarié concerné : c'est lui que la paie retient. */
    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'CASCADE')]
    private ?Employee $employee;

    /** Nom affiché (salarié ou compte), gardé si le compte disparaît. */
    #[ORM\Column(length: 80)]
    private string $personName;

    #[ORM\Column(length: 10)]
    private string $kind;

    #[ORM\Column(type: 'date_immutable', nullable: true)]
    private ?\DateTimeImmutable $startDate;

    /** Avance demandée (millimes) */
    #[ORM\Column(nullable: true)]
    private ?int $amount = null;

    /** Versement de l'avance, créé quand le propriétaire accepte (sortie d'argent « Salaires ») */
    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?SalaryPayment $salaryPayment = null;

    #[ORM\Column(type: 'date_immutable', nullable: true)]
    private ?\DateTimeImmutable $endDate;

    #[ORM\Column(length: 500, nullable: true)]
    private ?string $note;

    /** Clés de stockage des pièces jointes. @var list<string> */
    #[ORM\Column(type: 'json', options: ['default' => '[]'])]
    private array $files = [];

    #[ORM\Column(length: 10)]
    private string $status = self::PENDING;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?User $decidedBy = null;

    #[ORM\Column(nullable: true)]
    private ?\DateTimeImmutable $decidedAt = null;

    #[ORM\Column(length: 300, nullable: true)]
    private ?string $answer = null;

    #[ORM\Column]
    private \DateTimeImmutable $createdAt;

    /** Avis du gérant sur la demande d'un employé (approved | refused), avant la décision du propriétaire. */
    #[ORM\Column(length: 10, nullable: true)]
    private ?string $review = null;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?User $reviewedBy = null;

    #[ORM\Column(nullable: true)]
    private ?\DateTimeImmutable $reviewedAt = null;

    #[ORM\Column(length: 300, nullable: true)]
    private ?string $reviewNote = null;

    /** @param list<string> $files */
    public function __construct(Cafe $cafe, ?User $author, ?Employee $employee, string $personName, string $kind, ?\DateTimeImmutable $startDate, ?\DateTimeImmutable $endDate, ?string $note, array $files = [])
    {
        $this->cafe = $cafe;
        $this->author = $author;
        $this->employee = $employee;
        $this->personName = mb_substr($personName, 0, 80);
        $this->kind = $kind;
        $this->startDate = $startDate;
        $this->endDate = $endDate;
        $this->note = $note;
        $this->files = $files;
        $this->createdAt = new \DateTimeImmutable();
    }

    public function getId(): ?int { return $this->id; }
    public function getCafe(): Cafe { return $this->cafe; }
    public function getAuthor(): ?User { return $this->author; }
    public function getEmployee(): ?Employee { return $this->employee; }
    public function getPersonName(): string { return $this->personName; }
    public function getKind(): string { return $this->kind; }
    public function getStartDate(): ?\DateTimeImmutable { return $this->startDate; }
    public function getEndDate(): ?\DateTimeImmutable { return $this->endDate; }
    public function getNote(): ?string { return $this->note; }
    /** @return list<string> */
    public function getFiles(): array { return $this->files; }
    public function getStatus(): string { return $this->status; }
    public function getDecidedBy(): ?User { return $this->decidedBy; }
    public function getDecidedAt(): ?\DateTimeImmutable { return $this->decidedAt; }
    public function getAnswer(): ?string { return $this->answer; }
    public function getCreatedAt(): \DateTimeImmutable { return $this->createdAt; }
    public function getAmount(): ?int { return $this->amount; }
    public function setAmount(?int $amount): void { $this->amount = $amount; }
    public function getSalaryPayment(): ?SalaryPayment { return $this->salaryPayment; }
    public function setSalaryPayment(?SalaryPayment $payment): void { $this->salaryPayment = $payment; }
    /** Mois de salaire de l'avance : celui de la demande */
    public function getMonth(): string { return $this->createdAt->format('Y-m'); }

    /** @param list<string> $files */
    public function addFiles(array $files): void
    {
        $this->files = [...$this->files, ...$files];
    }

    public function decide(string $status, ?User $by, ?string $answer): void
    {
        $this->status = $status;
        $this->decidedBy = $by;
        $this->decidedAt = new \DateTimeImmutable();
        $this->answer = $answer;
    }

    public function getReview(): ?string { return $this->review; }
    public function getReviewedBy(): ?User { return $this->reviewedBy; }
    public function getReviewedAt(): ?\DateTimeImmutable { return $this->reviewedAt; }
    public function getReviewNote(): ?string { return $this->reviewNote; }

    /** Avis du gérant (étape 1) : la demande reste en attente du propriétaire. */
    public function review(string $opinion, ?User $by, ?string $note): void
    {
        $this->review = $opinion;
        $this->reviewedBy = $by;
        $this->reviewedAt = new \DateTimeImmutable();
        $this->reviewNote = $note;
    }

    /** Le propriétaire revient sur sa réponse : la demande attend de nouveau. */
    public function reopen(): void
    {
        $this->status = self::PENDING;
        $this->decidedBy = null;
        $this->decidedAt = null;
        $this->answer = null;
    }

    public function cancel(): void
    {
        $this->status = self::CANCELLED;
    }

    /** Une demande qui porte sur des journées (tout sauf un simple document). */
    public function hasDays(): bool
    {
        return !\in_array($this->kind, [self::DOCUMENT, self::ADVANCE], true) && null !== $this->startDate;
    }
}
