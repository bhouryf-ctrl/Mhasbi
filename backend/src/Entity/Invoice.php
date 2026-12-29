<?php

namespace App\Entity;

use App\Enum\DocumentStatus;
use App\Enum\InvoiceKind;
use App\Repository\InvoiceRepository;
use Doctrine\Common\Collections\ArrayCollection;
use Doctrine\Common\Collections\Collection;
use Doctrine\ORM\Mapping as ORM;

/**
 * Facture fournisseur scannée. Les montants sont en millimes (1 DT = 1 000 millimes).
 */
#[ORM\Entity(repositoryClass: InvoiceRepository::class)]
#[ORM\Index(columns: ['cafe_id', 'status'])]
class Invoice
{
    use Payable;

    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Cafe $cafe;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?Supplier $supplier = null;

    #[ORM\Column(length: 10, enumType: InvoiceKind::class)]
    private InvoiceKind $kind = InvoiceKind::Goods;

    /** Catégorie de charge d'une facture de frais généraux (les marchandises n'en ont pas). */
    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?ExpenseCategory $category = null;

    /** Nom du fournisseur tel que lu, quand il n'a pas été reconnu. */
    #[ORM\Column(length: 160, nullable: true)]
    private ?string $readSupplierName = null;

    #[ORM\Column(length: 60, nullable: true)]
    private ?string $number = null;

    #[ORM\Column(type: 'date_immutable', nullable: true)]
    private ?\DateTimeImmutable $issuedOn = null;

    #[ORM\Column(length: 20, enumType: DocumentStatus::class)]
    private DocumentStatus $status = DocumentStatus::Reading;

    /** Lecture automatique qui n'a rien donné : service (coupure), unreadable (photo illisible), file (photo introuvable) ; null si tout va bien. */
    #[ORM\Column(length: 20, nullable: true)]
    private ?string $readingError = null;

    #[ORM\Column(nullable: true)]
    private ?int $totalExclTax = null;

    #[ORM\Column(nullable: true)]
    private ?int $totalTax = null;

    /** Timbre fiscal et autres droits fixes figurant sur la facture. */
    #[ORM\Column]
    private int $stampDuty = 0;

    #[ORM\Column(nullable: true)]
    private ?int $totalInclTax = null;

    /** @var list<string> clés de stockage des pages, dans l'ordre */
    #[ORM\Column(type: 'json')]
    private array $pages = [];

    /** @var array<string, float> confiance de lecture des champs d'en-tête (0 à 1) */
    #[ORM\Column(type: 'json')]
    private array $confidence = [];

    /** @var Collection<int, InvoiceLine> */
    #[ORM\OneToMany(targetEntity: InvoiceLine::class, mappedBy: 'invoice', cascade: ['persist', 'remove'], orphanRemoval: true)]
    #[ORM\OrderBy(['position' => 'ASC'])]
    private Collection $lines;

    /** @var Collection<int, InvoicePayment> paiements notés un par un ; une facture marquée payée d'un coup n'en a pas */
    #[ORM\OneToMany(targetEntity: InvoicePayment::class, mappedBy: 'invoice', cascade: ['persist', 'remove'], orphanRemoval: true, fetch: 'EAGER')]
    #[ORM\OrderBy(['id' => 'ASC'])]
    private Collection $payments;

    #[ORM\Column]
    private \DateTimeImmutable $createdAt;

    #[ORM\Column(nullable: true)]
    private ?\DateTimeImmutable $validatedAt = null;

    /** @param list<string> $pages */
    public function __construct(Cafe $cafe, array $pages = [])
    {
        $this->cafe = $cafe;
        $this->pages = $pages;
        $this->lines = new ArrayCollection();
        $this->payments = new ArrayCollection();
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

    public function getSupplier(): ?Supplier
    {
        return $this->supplier;
    }

    public function setSupplier(?Supplier $supplier): static
    {
        $this->supplier = $supplier;

        return $this;
    }

    public function getKind(): InvoiceKind
    {
        return $this->kind;
    }

    public function setKind(InvoiceKind $kind): static
    {
        $this->kind = $kind;

        return $this;
    }

    public function isOverhead(): bool
    {
        return InvoiceKind::Overhead === $this->kind;
    }

    public function getCategory(): ?ExpenseCategory
    {
        return $this->category;
    }

    public function setCategory(?ExpenseCategory $category): static
    {
        $this->category = $category;

        return $this;
    }

    public function getReadSupplierName(): ?string
    {
        return $this->readSupplierName;
    }

    public function setReadSupplierName(?string $readSupplierName): static
    {
        $this->readSupplierName = $readSupplierName;

        return $this;
    }

    public function getNumber(): ?string
    {
        return $this->number;
    }

    public function setNumber(?string $number): static
    {
        $this->number = null === $number ? null : trim($number);

        return $this;
    }

    public function getIssuedOn(): ?\DateTimeImmutable
    {
        return $this->issuedOn;
    }

    /** Délai de paiement retenu pour une facture sans échéance écrite : l'usage le plus courant. */
    public const DEFAULT_TERM_DAYS = 30;

    /** Jour où la facture doit être payée : l'échéance écrite, sinon 30 jours après la date de facture. */
    public function getDueOn(): ?\DateTimeImmutable
    {
        return $this->getDueDate() ?? $this->issuedOn?->modify('+'.self::DEFAULT_TERM_DAYS.' days');
    }

    public function isOverdue(): bool
    {
        return $this->isValidated() && null === $this->getPaidOn() && null !== $this->getDueOn() && $this->getDueOn() < new \DateTimeImmutable('today');
    }

    /** Ce que la facture coûte en tout, timbre compris. */
    public function getAmountToPay(): int
    {
        return $this->totalInclTax ?? (int) $this->totalExclTax + (int) $this->totalTax + $this->stampDuty;
    }

    /** @return Collection<int, InvoicePayment> */
    public function getPayments(): Collection
    {
        return $this->payments;
    }

    public function getPaymentsTotal(): int
    {
        return array_sum($this->payments->map(static fn (InvoicePayment $p) => $p->getAmount())->toArray());
    }

    /** Part réglée d'un coup (« payée le… ») en plus des paiements notés un par un. */
    public function getSettledRest(): int
    {
        return $this->isPaid() ? max(0, $this->getAmountToPay() - $this->getPaymentsTotal()) : 0;
    }

    public function getPaidAmount(): int
    {
        return $this->isPaid() ? $this->getAmountToPay() : $this->getPaymentsTotal();
    }

    /** Ce qui reste dû au fournisseur. */
    public function getRemaining(): int
    {
        return $this->getAmountToPay() - $this->getPaidAmount();
    }

    /** Note un paiement ; quand tout est payé, la facture est réglée à la date de ce paiement. */
    public function addPayment(InvoicePayment $payment): static
    {
        $this->payments->add($payment);

        return $this->settleIfCovered();
    }

    public function removePayment(InvoicePayment $payment): static
    {
        $this->payments->removeElement($payment);

        return $this->markUnpaid();
    }

    /** Les paiements notés couvrent toute la facture : elle est réglée à la date du dernier. */
    public function settleIfCovered(): static
    {
        if (!$this->payments->isEmpty() && !$this->isPaid() && $this->getPaymentsTotal() >= $this->getAmountToPay()) {
            $last = $this->payments->last();
            $this->markPaid($last->getPaidOn(), $last->getMethod());
        }

        return $this;
    }

    public function setIssuedOn(?\DateTimeImmutable $issuedOn): static
    {
        $this->issuedOn = $issuedOn;

        return $this;
    }

    public function getStatus(): DocumentStatus
    {
        return $this->status;
    }

    public function getReadingError(): ?string
    {
        return $this->readingError;
    }

    public function setReadingError(?string $error): void
    {
        $this->readingError = $error;
    }

    public function setStatus(DocumentStatus $status): void
    {
        $this->status = $status;
        if (DocumentStatus::Validated === $status) {
            $this->validatedAt = new \DateTimeImmutable();
        }
    }

    public function isValidated(): bool
    {
        return DocumentStatus::Validated === $this->status;
    }

    public function getTotalExclTax(): ?int
    {
        return $this->totalExclTax;
    }

    public function getTotalTax(): ?int
    {
        return $this->totalTax;
    }

    public function getStampDuty(): int
    {
        return $this->stampDuty;
    }

    public function getTotalInclTax(): ?int
    {
        return $this->totalInclTax;
    }

    public function setTotals(?int $exclTax, ?int $tax, int $stampDuty, ?int $inclTax): static
    {
        $this->totalExclTax = $exclTax;
        $this->totalTax = $tax;
        $this->stampDuty = $stampDuty;
        $this->totalInclTax = $inclTax;

        return $this;
    }

    /** @return list<string> */
    public function getPages(): array
    {
        return $this->pages;
    }

    /** @return array<string, float> */
    public function getConfidence(): array
    {
        return $this->confidence;
    }

    /** @param array<string, float> $confidence */
    public function setConfidence(array $confidence): static
    {
        $this->confidence = $confidence;

        return $this;
    }

    /** @return Collection<int, InvoiceLine> */
    public function getLines(): Collection
    {
        return $this->lines;
    }

    public function addLine(InvoiceLine $line): static
    {
        $line->attachTo($this, $this->lines->count());
        $this->lines->add($line);

        return $this;
    }

    public function clearLines(): void
    {
        $this->lines->clear();
    }

    public function getCreatedAt(): \DateTimeImmutable
    {
        return $this->createdAt;
    }

    public function getValidatedAt(): ?\DateTimeImmutable
    {
        return $this->validatedAt;
    }
}
