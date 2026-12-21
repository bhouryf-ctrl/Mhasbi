<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/**
 * Journal des envois du résumé du soir : une ligne par canal et par destinataire.
 * La ligne « run » (une seule par établissement et par jour, index unique) évite tout doublon
 * de l'envoi planifié ; les aperçus demandés depuis les réglages sont notés « preview ».
 */
#[ORM\Entity]
#[ORM\Index(columns: ['cafe_id', 'business_date'], name: 'IDX_EVENING_LOG_CAFE_DATE')]
#[ORM\Index(columns: ['cafe_id'], name: 'IDX_EVENING_LOG_CAFE')]
#[ORM\UniqueConstraint(name: 'UNIQ_EVENING_LOG_RUN', columns: ['cafe_id', 'business_date'], options: ['where' => "channel = 'run'"])]
class EveningSummaryLog
{
    public const SCHEDULED = 'scheduled';
    public const PREVIEW = 'preview';

    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\Column(type: 'datetime_immutable')]
    private \DateTimeImmutable $createdAt;

    public function __construct(
        #[ORM\ManyToOne]
        #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
        private Cafe $cafe,
        #[ORM\Column(type: 'date_immutable')]
        private \DateTimeImmutable $businessDate,
        #[ORM\Column(length: 10)]
        private string $kind,
        /** whatsapp, email, app ou run */
        #[ORM\Column(length: 10)]
        private string $channel,
        #[ORM\Column(length: 120, options: ['default' => ''])]
        private string $recipient,
        /** sent, failed ou skipped */
        #[ORM\Column(length: 10)]
        private string $status,
        #[ORM\Column(length: 255, nullable: true)]
        private ?string $detail = null,
    ) {
        $this->createdAt = new \DateTimeImmutable();
    }

    public function getId(): ?int { return $this->id; }
    public function getCafe(): Cafe { return $this->cafe; }
    public function getBusinessDate(): \DateTimeImmutable { return $this->businessDate; }
    public function getKind(): string { return $this->kind; }
    public function getChannel(): string { return $this->channel; }
    public function getRecipient(): string { return $this->recipient; }
    public function getStatus(): string { return $this->status; }
    public function getDetail(): ?string { return $this->detail; }
    public function getCreatedAt(): \DateTimeImmutable { return $this->createdAt; }
}
