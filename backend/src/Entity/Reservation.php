<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/**
 * Réservation d'une table : demandée par le client depuis la carte en ligne (à confirmer),
 * ou saisie par l'équipe (confirmée aussitôt). Une table attribuée ne peut pas être réservée deux fois
 * sur le même créneau ; elle apparaît comme réservée dans « Tables maintenant » de l'écran Réservations.
 */
#[ORM\Entity]
#[ORM\Index(name: 'reservation_day', columns: ['cafe_id', 'starts_at'])]
class Reservation
{
    public const PENDING = 'pending';
    public const CONFIRMED = 'confirmed';
    public const REFUSED = 'refused';
    public const CANCELLED = 'cancelled';
    public const ARRIVED = 'arrived';
    public const NO_SHOW = 'no_show';
    /** Client reparti : la table est libérée avant la fin prévue */
    public const LEFT = 'left';

    public const LABELS = [
        self::PENDING => 'À confirmer',
        self::CONFIRMED => 'Confirmée',
        self::REFUSED => 'Refusée',
        self::CANCELLED => 'Annulée',
        self::ARRIVED => 'Client arrivé',
        self::NO_SHOW => 'Absent',
        self::LEFT => 'Terminée',
    ];

    /** Statuts qui gardent la table */
    public const HOLDING = [self::PENDING, self::CONFIRMED, self::ARRIVED];

    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Cafe $cafe;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?DiningTable $diningTable = null;

    #[ORM\Column(length: 80)]
    private string $customerName;

    #[ORM\Column(length: 20)]
    private string $phone;

    #[ORM\Column]
    private int $partySize;

    #[ORM\Column]
    private \DateTimeImmutable $startsAt;

    /** Durée pendant laquelle la table est gardée, en minutes */
    #[ORM\Column]
    private int $durationMinutes;

    #[ORM\Column(length: 200, nullable: true)]
    private ?string $note;

    #[ORM\Column(length: 10)]
    private string $status = self::PENDING;

    /** online (carte en ligne) ou staff (saisie par l'équipe) */
    #[ORM\Column(length: 6)]
    private string $source;

    /** Jeton de suivi donné au client : il voit l'état de sa réservation, et seulement la sienne */
    #[ORM\Column(length: 32, unique: true)]
    private string $trackingToken;

    #[ORM\Column]
    private \DateTimeImmutable $createdAt;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?User $handledBy = null;

    #[ORM\Column(nullable: true)]
    private ?\DateTimeImmutable $handledAt = null;

    /** Motif du refus ou de l'annulation, montré au client */
    #[ORM\Column(length: 200, nullable: true)]
    private ?string $reason = null;

    /** Rappel envoyé au client (WhatsApp ou SMS) avant l'heure */
    #[ORM\Column(nullable: true)]
    private ?\DateTimeImmutable $remindedAt = null;

    /** Le client a confirmé sa venue depuis sa page (après le rappel) */
    #[ORM\Column(nullable: true)]
    private ?\DateTimeImmutable $customerConfirmedAt = null;

    /** Personnes déjà entrées avec le QR code (un scan par personne, au plus le nombre de places) */
    #[ORM\Column(options: ['default' => 0])]
    private int $arrivedGuests = 0;

    /** Autres tables réunies pour un grand groupe (identifiants), en plus de la table principale */
    #[ORM\Column(type: 'json', options: ['default' => '[]'])]
    private array $extraTables = [];

    /** Table choisie par le client sur le plan, en ligne */
    #[ORM\Column(options: ['default' => false])]
    private bool $tableChosen = false;

    public function __construct(Cafe $cafe, string $customerName, string $phone, int $partySize, \DateTimeImmutable $startsAt, int $durationMinutes, ?string $note, string $source)
    {
        $this->cafe = $cafe;
        $this->customerName = $customerName;
        $this->phone = $phone;
        $this->partySize = $partySize;
        $this->startsAt = $startsAt;
        $this->durationMinutes = $durationMinutes;
        $this->note = null === $note || '' === trim($note) ? null : trim($note);
        $this->source = $source;
        $this->trackingToken = bin2hex(random_bytes(16));
        $this->createdAt = new \DateTimeImmutable();
    }

    public function getId(): ?int
    {
        return $this->id;
    }

    public function getCafe(): Cafe
    {
        return $this->cafe;
    }

    public function getDiningTable(): ?DiningTable
    {
        return $this->diningTable;
    }

    public function setDiningTable(?DiningTable $table): void
    {
        $this->diningTable = $table;
        if (null === $table) {
            $this->extraTables = [];
            $this->tableChosen = false;
        }
    }

    public function isTableChosen(): bool
    {
        return $this->tableChosen;
    }

    public function markTableChosen(): void
    {
        $this->tableChosen = true;
    }

    /** @return list<int> */
    public function getExtraTableIds(): array
    {
        return array_values(array_map('intval', $this->extraTables));
    }

    /** @param list<int> $ids */
    public function setExtraTableIds(array $ids): void
    {
        $this->extraTables = array_values(array_unique(array_map('intval', $ids)));
    }

    /** @return list<int> toutes les tables gardées par cette réservation */
    public function getTableIds(): array
    {
        return null === $this->diningTable ? [] : [$this->diningTable->getId(), ...$this->getExtraTableIds()];
    }

    public function getCustomerName(): string
    {
        return $this->customerName;
    }

    public function getPhone(): string
    {
        return $this->phone;
    }

    public function getPartySize(): int
    {
        return $this->partySize;
    }

    public function getStartsAt(): \DateTimeImmutable
    {
        return $this->startsAt;
    }

    public function getEndsAt(): \DateTimeImmutable
    {
        return $this->startsAt->modify(sprintf('+%d minutes', $this->durationMinutes));
    }

    public function getDurationMinutes(): int
    {
        return $this->durationMinutes;
    }

    public function getNote(): ?string
    {
        return $this->note;
    }

    /** Modification par l'équipe */
    public function update(string $customerName, string $phone, int $partySize, \DateTimeImmutable $startsAt, int $durationMinutes, ?string $note): void
    {
        $this->customerName = $customerName;
        $this->phone = $phone;
        $this->partySize = $partySize;
        $this->startsAt = $startsAt;
        $this->durationMinutes = $durationMinutes;
        $this->note = null === $note || '' === trim($note) ? null : trim($note);
    }

    public function getStatus(): string
    {
        return $this->status;
    }

    public function getStatusLabel(): string
    {
        return self::LABELS[$this->status];
    }

    public function holdsTable(): bool
    {
        return \in_array($this->status, self::HOLDING, true);
    }

    public function setStatus(string $status, ?User $by, ?string $reason = null): void
    {
        $this->status = $status;
        // L'arrivée et le départ du client ne remplacent pas la personne qui a confirmé ou refusé
        if (!\in_array($status, [self::ARRIVED, self::LEFT], true)) {
            $this->handledBy = $by;
            $this->handledAt = new \DateTimeImmutable();
        }
        if (null !== $reason) {
            $this->reason = '' === trim($reason) ? null : mb_substr(trim($reason), 0, 200);
        }
    }

    public function getSource(): string
    {
        return $this->source;
    }

    /** Code d'arrivée lisible (8 caractères), imprimé sous le QR code du client */
    public function getArrivalCode(): string
    {
        return strtoupper(substr($this->trackingToken, 0, 4).' '.substr($this->trackingToken, 4, 4));
    }

    public function getArrivedGuests(): int
    {
        return $this->arrivedGuests;
    }

    /** Places encore libres pour entrer avec ce QR code */
    public function getRemainingGuests(): int
    {
        return max(0, $this->partySize - $this->arrivedGuests);
    }

    public function admitGuests(int $count): void
    {
        $this->arrivedGuests = min($this->partySize, $this->arrivedGuests + $count);
    }

    public function getRemindedAt(): ?\DateTimeImmutable
    {
        return $this->remindedAt;
    }

    public function markReminded(): void
    {
        $this->remindedAt = new \DateTimeImmutable();
    }

    /** Heure ou groupe changé : un nouveau rappel et une nouvelle confirmation du client */
    public function resetReminder(): void
    {
        $this->remindedAt = null;
        $this->customerConfirmedAt = null;
    }

    public function getCustomerConfirmedAt(): ?\DateTimeImmutable
    {
        return $this->customerConfirmedAt;
    }

    public function confirmByCustomer(): void
    {
        $this->customerConfirmedAt ??= new \DateTimeImmutable();
    }

    public function getTrackingToken(): string
    {
        return $this->trackingToken;
    }

    public function getCreatedAt(): \DateTimeImmutable
    {
        return $this->createdAt;
    }

    public function getHandledBy(): ?User
    {
        return $this->handledBy;
    }

    public function getReason(): ?string
    {
        return $this->reason;
    }

    /** Vrai si les deux créneaux se chevauchent */
    public function overlaps(\DateTimeImmutable $start, \DateTimeImmutable $end): bool
    {
        return $this->startsAt < $end && $start < $this->getEndsAt();
    }
}
