<?php

namespace App\Entity;

use App\Enum\DocumentStatus;
use App\Repository\CashClosureRepository;
use Doctrine\Common\Collections\ArrayCollection;
use Doctrine\Common\Collections\Collection;
use Doctrine\ORM\Mapping as ORM;

/**
 * Clôture de caisse : un bordereau scanné pour une caisse et une journée.
 */
#[ORM\Entity(repositoryClass: CashClosureRepository::class)]
#[ORM\Index(columns: ['cafe_id', 'business_date'])]
class CashClosure
{
    /** Ticket sans détail des articles : toute la vente tient sur cette ligne, reliée à un seul article */
    public const TOTAL_LINE = 'Ventes de la caisse';

    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Cafe $cafe;

    /** Identifiant de la caisse, choisi par le gérant au scan (un café peut en avoir plusieurs). */
    #[ORM\Column(length: 30)]
    private string $register;

    #[ORM\Column(type: 'date_immutable', nullable: true)]
    private ?\DateTimeImmutable $businessDate = null;

    #[ORM\Column(length: 20, enumType: DocumentStatus::class)]
    private DocumentStatus $status = DocumentStatus::Reading;

    /** Lecture automatique qui n'a rien donné : service (coupure), too_long (trop de lignes), unreadable (photo illisible), file (photo introuvable) ; null si tout va bien. */
    #[ORM\Column(length: 20, nullable: true)]
    private ?string $readingError = null;

    /** Numéro imprimé sur le ticket (« Z n° 128 ») : reconnaît un ticket déjà enregistré */
    #[ORM\Column(length: 40, nullable: true)]
    private ?string $ticketNumber = null;

    /** Journée imprimée sur le ticket, à comparer à la journée choisie */
    #[ORM\Column(type: 'date_immutable', nullable: true)]
    private ?\DateTimeImmutable $ticketDate = null;

    /** @var array<string, float> certitude de lecture de la date et des totaux ; vidée dès que le gérant enregistre */
    #[ORM\Column(type: 'json', options: ['default' => '{}'])]
    private array $confidence = [];

    /**
     * Ticket qui vérifie un comptage au lieu d'être une vente : ce qui a été lu et le résultat de la comparaison.
     * Ses montants et ses lignes restent alors vides, pour que la journée ne soit comptée qu'une fois (voir TicketCheck).
     *
     * @var ?array<string, mixed>
     */
    #[ORM\Column(type: 'json', nullable: true)]
    private ?array $ticketCheck = null;

    /**
     * Relevé de la machine à café fait avec ce comptage (voir CoffeeMachine) ; null : pas de relevé.
     *
     * @var ?array<string, mixed>
     */
    #[ORM\Column(type: 'json', nullable: true)]
    private ?array $coffeeMachine = null;

    /** Recopié du ticket d'une autre caisse, sans photo : il reste un ticket même quand ses lignes sont détaillées à la main */
    #[ORM\Column(options: ['default' => false])]
    private bool $copiedTicket = false;

    /** Jetons payés au service de lecture pour ce ticket : donne le coût réel d'une lecture */
    #[ORM\Column(nullable: true)]
    private ?int $inputTokens = null;

    #[ORM\Column(nullable: true)]
    private ?int $outputTokens = null;

    /** Total encaissé lu sur le bordereau, en millimes. */
    #[ORM\Column(nullable: true)]
    private ?int $totalCollected = null;

    #[ORM\Column(nullable: true)]
    private ?int $cashAmount = null;

    #[ORM\Column(nullable: true)]
    private ?int $cardAmount = null;

    /** Part vendue à crédit (« kredi ») : ni dans le tiroir ni en banque, due par les clients (millimes) */
    #[ORM\Column(options: ['default' => 0])]
    private int $creditAmount = 0;

    /** Remboursements de crédits reçus en espèces ce jour-là : ils sont dans le tiroir sans être des ventes (millimes) */
    #[ORM\Column(options: ['default' => 0])]
    private int $creditRepaid = 0;

    /** Fond de caisse laissé dans le tiroir le matin (millimes) : compté mais pas vendu */
    #[ORM\Column(nullable: true)]
    private ?int $openingFloat = null;

    /** Espèces sorties du tiroir pendant la journée (achats payés en espèces), notées au comptage (millimes) */
    #[ORM\Column(options: ['default' => 0])]
    private int $drawerOuts = 0;

    /** Dépenses et factures du jour payées en espèces, notées ailleurs qu'au comptage : retirées de l'attendu une seule fois (millimes) */
    #[ORM\Column(options: ['default' => 0])]
    private int $dayOuts = 0;

    /** Motif de l'écart choisi en comptant le tiroir : monnaie, depense, vente */
    #[ORM\Column(length: 20, nullable: true)]
    private ?string $gapReason = null;

    /** Ticket photographié pour un service (« Matin », « Soir ») : il partage le tiroir de la journée */
    #[ORM\Column(options: ['default' => false])]
    private bool $forService = false;

    /** Qui a enregistré cette vente */
    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?User $recordedBy = null;

    /** Espèces d'autres ventes tombées dans le même tiroir (tables, autres services du jour), attendues en plus au comptage (millimes) */
    #[ORM\Column(options: ['default' => 0])]
    private int $sharedCash = 0;

    /** Vente dont le comptage du tiroir contient aussi les espèces de celle-ci (« Matin » compté avec « Soir ») */
    #[ORM\ManyToOne(targetEntity: self::class)]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?self $countedWith = null;

    /** Additions des tables pas encore réglées : vendues, mais pas encore dans le tiroir (millimes) */
    #[ORM\Column(options: ['default' => 0])]
    private int $openAmount = 0;

    /** Nombre de couverts (clients servis) indiqué par le gérant : base du ticket moyen. */
    #[ORM\Column(nullable: true)]
    private ?int $covers = null;

    /** Espèces comptées dans le tiroir par le gérant à la clôture (contrôle de caisse). */
    #[ORM\Column(nullable: true)]
    private ?int $countedCash = null;

    /** Remises partenaires de cette caisse ce jour-là (le chiffre d'affaires net les retire) */
    #[ORM\Column(options: ['default' => 0])]
    private int $partnerDiscount = 0;

    /** Ce qui n'entre pas dans le tiroir à cause des partenaires : remises, et passages facturés au mois */
    #[ORM\Column(options: ['default' => 0])]
    private int $partnerDeduction = 0;

    /** Qui a compté la caisse : base des écarts par personne. */
    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?User $countedBy = null;

    /** @var list<string> */
    #[ORM\Column(type: 'json')]
    private array $pages = [];

    /** @var Collection<int, SaleLine> */
    #[ORM\OneToMany(targetEntity: SaleLine::class, mappedBy: 'closure', cascade: ['persist', 'remove'], orphanRemoval: true)]
    #[ORM\OrderBy(['position' => 'ASC'])]
    private Collection $lines;

    #[ORM\Column]
    private \DateTimeImmutable $createdAt;

    #[ORM\Column(nullable: true)]
    private ?\DateTimeImmutable $validatedAt = null;

    /** @param list<string> $pages */
    public function __construct(Cafe $cafe, string $register = '1', array $pages = [])
    {
        $this->cafe = $cafe;
        $this->register = $register;
        $this->pages = $pages;
        $this->lines = new ArrayCollection();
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

    public function getRegister(): string
    {
        return $this->register;
    }

    public function setRegister(string $register): static
    {
        $this->register = $register;

        return $this;
    }

    public function getBusinessDate(): ?\DateTimeImmutable
    {
        return $this->businessDate;
    }

    public function setBusinessDate(?\DateTimeImmutable $businessDate): static
    {
        $this->businessDate = $businessDate;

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

    public function getTicketNumber(): ?string
    {
        return $this->ticketNumber;
    }

    public function getTicketDate(): ?\DateTimeImmutable
    {
        return $this->ticketDate;
    }

    public function setTicket(?string $number, ?\DateTimeImmutable $date): static
    {
        $number = null === $number ? '' : mb_substr(trim($number), 0, 40);
        $this->ticketNumber = '' === $number ? null : $number;
        $this->ticketDate = $date;

        return $this;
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

    /** @return ?array<string, mixed> */
    public function getTicketCheck(): ?array
    {
        return $this->ticketCheck;
    }

    /** @param ?array<string, mixed> $check */
    public function setTicketCheck(?array $check): static
    {
        $this->ticketCheck = $check;

        return $this;
    }

    /** @return ?array<string, mixed> */
    public function getCoffeeMachine(): ?array
    {
        return $this->coffeeMachine;
    }

    /** @param ?array<string, mixed> $reading */
    public function setCoffeeMachine(?array $reading): static
    {
        $this->coffeeMachine = $reading;

        return $this;
    }

    /** Ticket qui vérifie un comptage : il n'est pas une vente */
    public function isCheck(): bool
    {
        return null !== $this->ticketCheck;
    }

    /** Vente venue du ticket d'une autre caisse, photographié ou recopié à la main */
    public function isTicket(): bool
    {
        return [] !== $this->pages || $this->copiedTicket || $this->isTotalOnly();
    }

    public function markCopiedTicket(): static
    {
        $this->copiedTicket = true;

        return $this;
    }

    /** Ventes comptées dans Mhasbi pour un service */
    public function isCount(): bool
    {
        return !$this->isCheck() && !$this->isTicket() && \App\Service\Register\ServiceDrawer::isService($this);
    }

    /** Copie sans lignes, à remplir pour l'affichage ; Doctrine ne la connaît pas et ne l'enregistre jamais */
    public function detachedCopy(): self
    {
        $copy = clone $this;
        $copy->lines = new ArrayCollection();
        $copy->keptVatRates = [];

        return $copy;
    }

    public function getInputTokens(): ?int
    {
        return $this->inputTokens;
    }

    public function getOutputTokens(): ?int
    {
        return $this->outputTokens;
    }

    /** Une photo relue s'ajoute : elle a été payée aussi */
    public function addTokens(int $input, int $output): static
    {
        $this->inputTokens = ($this->inputTokens ?? 0) + $input;
        $this->outputTokens = ($this->outputTokens ?? 0) + $output;

        return $this;
    }

    /** Vente enregistrée au total, sans le détail des articles */
    public function isTotalOnly(): bool
    {
        return 1 === $this->lines->count() && self::TOTAL_LINE === $this->lines->first()->getLabel();
    }

    public function getTotalCollected(): ?int
    {
        return $this->totalCollected;
    }

    public function getCashAmount(): ?int
    {
        return $this->cashAmount;
    }

    public function getCardAmount(): ?int
    {
        return $this->cardAmount;
    }

    public function setAmounts(?int $totalCollected, ?int $cashAmount = null, ?int $cardAmount = null): static
    {
        $this->totalCollected = $totalCollected;
        $this->cashAmount = $cashAmount;
        $this->cardAmount = $cardAmount;

        return $this;
    }

    public function getCreditAmount(): int
    {
        return $this->creditAmount;
    }

    public function setCreditAmount(int $amount): static
    {
        $this->creditAmount = max(0, $amount);

        return $this;
    }

    public function getCreditRepaid(): int
    {
        return $this->creditRepaid;
    }

    public function setCreditRepaid(int $amount): static
    {
        $this->creditRepaid = max(0, $amount);

        return $this;
    }

    public function getOpeningFloat(): ?int
    {
        return $this->openingFloat;
    }

    public function getDrawerOuts(): int
    {
        return $this->drawerOuts;
    }

    public function getDayOuts(): int
    {
        return $this->dayOuts;
    }

    public function setDayOuts(int $amount): static
    {
        $this->dayOuts = max(0, $amount);

        return $this;
    }

    public function getGapReason(): ?string
    {
        return $this->gapReason;
    }

    public function setGapReason(?string $reason): static
    {
        $this->gapReason = $reason;

        return $this;
    }

    public function isForService(): bool
    {
        return $this->forService;
    }

    public function setForService(bool $forService): static
    {
        $this->forService = $forService;

        return $this;
    }

    public function getRecordedBy(): ?User
    {
        return $this->recordedBy;
    }

    public function setRecordedBy(?User $user): static
    {
        $this->recordedBy = $user;

        return $this;
    }

    public function getSharedCash(): int
    {
        return $this->sharedCash;
    }

    public function setSharedCash(int $amount): static
    {
        $this->sharedCash = max(0, $amount);

        return $this;
    }

    public function getCountedWith(): ?self
    {
        return $this->countedWith;
    }

    public function setCountedWith(?self $closure): static
    {
        $this->countedWith = $closure;

        return $this;
    }

    public function getOpenAmount(): int
    {
        return $this->openAmount;
    }

    public function setOpenAmount(int $amount): static
    {
        $this->openAmount = max(0, $amount);

        return $this;
    }

    /** Fond de caisse et sorties du tiroir : l'écart compare le compté à fond + ventes en espèces − sorties */
    public function setDrawer(?int $openingFloat, int $outs): static
    {
        // Zéro est une réponse (tiroir vidé) ; null : pas indiqué
        $this->openingFloat = null === $openingFloat ? null : max(0, $openingFloat);
        $this->drawerOuts = max(0, $outs);

        return $this;
    }

    public function getCovers(): ?int
    {
        return $this->covers;
    }

    public function setCovers(?int $covers): static
    {
        $this->covers = null !== $covers && $covers > 0 ? $covers : null;

        return $this;
    }

    /** Ticket moyen en millimes, si les couverts sont connus. */
    public function getAverageTicket(): ?int
    {
        return null === $this->covers || null === $this->totalCollected ? null : intdiv($this->totalCollected, $this->covers);
    }

    public function getCountedCash(): ?int
    {
        return $this->countedCash;
    }

    public function setCountedCash(?int $countedCash, ?User $by = null): static
    {
        $this->countedCash = $countedCash;
        $this->countedBy = null === $countedCash ? null : $by;

        return $this;
    }

    public function getCountedBy(): ?User
    {
        return $this->countedBy;
    }

    /**
     * Espèces attendues dans le tiroir : la part espèces du bordereau, ou tout le total encaissé
     * quand le bordereau ne détaille pas les modes de paiement.
     */
    public function getExpectedCash(): ?int
    {
        $base = $this->cashAmount ?? (null === $this->cardAmount ? $this->totalCollected : null);

        // Remises partenaires : de l'argent qui n'est jamais entré, pas une fuite ; crédits remboursés en espèces : entrés en plus
        return null === $base ? null : $base - $this->partnerDeduction + $this->creditRepaid + $this->sharedCash;
    }

    /** Chiffre d'affaires net des remises partenaires */
    public function getNetCollected(): ?int
    {
        return null === $this->totalCollected ? null : $this->totalCollected - $this->partnerDiscount;
    }

    public function getPartnerDiscount(): int
    {
        return $this->partnerDiscount;
    }

    public function getPartnerDeduction(): int
    {
        return $this->partnerDeduction;
    }

    public function setPartnerAmounts(int $discount, int $deduction): static
    {
        $this->partnerDiscount = $discount;
        $this->partnerDeduction = $deduction;

        return $this;
    }

    /** Écart de caisse : positif si le tiroir contient plus que prévu. */
    /** Espèces venues des ventes : le compté, moins le fond de caisse, plus ce qui a été sorti du tiroir */
    public function getCountedSalesCash(): ?int
    {
        return null === $this->countedCash ? null : $this->countedCash - ($this->openingFloat ?? 0) + $this->drawerOuts + $this->dayOuts;
    }

    public function getCashGap(): ?int
    {
        $expected = $this->getExpectedCash();
        $counted = $this->getCountedSalesCash();

        return null === $counted || null === $expected ? null : $counted - $expected;
    }

    /** @return list<string> */
    public function getPages(): array
    {
        return $this->pages;
    }

    /** @param list<string> $keys photos ajoutées après coup, pour un morceau du ticket qui manquait */
    public function addPages(array $keys): void
    {
        $this->pages = [...$this->pages, ...$keys];
    }

    /** @return Collection<int, SaleLine> */
    public function getLines(): Collection
    {
        return $this->lines;
    }

    public function addLine(SaleLine $line): static
    {
        $line->attachTo($this, $this->lines->count());
        $this->lines->add($line);
        $kept = $this->keptVatRates[$line->getArticle()?->getId() ?? 0] ?? null;
        if (null !== $kept) {
            $line->freezeVatRate($kept);
        }

        return $this;
    }

    /** @var array<int, int> taux de TVA déjà retenus, par article, quand les lignes sont remplacées */
    private array $keptVatRates = [];

    public function clearLines(): void
    {
        foreach ($this->lines as $line) {
            if ($line->isVatRateFrozen() && null !== $line->getArticle()?->getId()) {
                $this->keptVatRates[$line->getArticle()->getId()] = $line->getVatRate();
            }
        }
        $this->lines->clear();
    }

    /** À la validation : chaque vente garde son taux de TVA, même si l'article en change plus tard */
    public function freezeVatRates(): void
    {
        foreach ($this->lines as $line) {
            $line->freezeVatRate($line->getVatRate());
        }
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
