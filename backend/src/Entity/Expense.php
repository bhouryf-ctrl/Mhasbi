<?php

namespace App\Entity;

use App\Repository\ExpenseRepository;
use Doctrine\ORM\Mapping as ORM;

/**
 * Charge saisie sans facture scannée : loyer, salaires, remboursement de crédit…
 * Montants en millimes.
 */
#[ORM\Entity(repositoryClass: ExpenseRepository::class)]
#[ORM\Index(columns: ['cafe_id', 'incurred_on'])]
#[ORM\UniqueConstraint(columns: ['recurring_id', 'period'])]
class Expense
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
    #[ORM\JoinColumn(nullable: false)]
    private ExpenseCategory $category;

    #[ORM\Column(length: 160)]
    private string $label;

    #[ORM\Column(type: 'date_immutable')]
    private \DateTimeImmutable $incurredOn;

    #[ORM\Column]
    private int $amountExclTax;

    #[ORM\Column]
    private int $vat;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?RecurringExpense $recurring = null;

    /** Mois généré (AAAA-MM) pour une charge récurrente : empêche de la générer deux fois. */
    #[ORM\Column(length: 7, nullable: true)]
    private ?string $period = null;

    /**
     * Retenue à la source gardée par le café sur ce paiement (loyer, honoraires…), en millimes :
     * versée à l'État avec la déclaration du mois, le bénéficiaire reçoit le reste et un certificat.
     */
    #[ORM\Column(options: ['default' => 0])]
    private int $withholding = 0;

    /** Fournisseur de la dépense et son matricule fiscal : sans eux, la TVA ne se déduit pas (Code de la TVA, art. 9 et 18) */
    #[ORM\Column(length: 120, nullable: true)]
    private ?string $supplierName = null;

    #[ORM\Column(length: 30, nullable: true)]
    private ?string $supplierTaxId = null;

    /** Photo de la facture (clé de stockage) */
    #[ORM\Column(length: 255, nullable: true)]
    private ?string $receipt = null;

    /**
     * Dépenses saisies avant la règle « facture + matricule » : leur TVA reste déduite comme avant.
     * Vrai pour les anciennes lignes (valeur par défaut de la colonne), faux pour les nouvelles.
     */
    #[ORM\Column(options: ['default' => true])]
    private bool $vatGrandfathered = false;

    /** Notée en comptant le tiroir : son montant est déjà dans les sorties de ce comptage */
    public const FROM_COUNT = 'count';
    /** Ajoutée pendant la clôture de la journée : elle peut y être enlevée */
    public const FROM_CLOSING = 'closing';

    #[ORM\Column(length: 10, nullable: true)]
    private ?string $origin = null;

    /** Taux de la retenue, en pour cent (pour le certificat) */
    #[ORM\Column(type: 'float', nullable: true)]
    private ?float $withholdingRate = null;

    public function __construct(ExpenseCategory $category, string $label, \DateTimeImmutable $incurredOn, int $amountExclTax, int $vat = 0)
    {
        $this->cafe = $category->getCafe();
        $this->category = $category;
        $this->label = $label;
        $this->incurredOn = $incurredOn;
        $this->amountExclTax = $amountExclTax;
        $this->vat = $vat;
    }

    public static function fromRecurring(RecurringExpense $recurring, \DateTimeImmutable $date): self
    {
        $expense = new self($recurring->getCategory(), $recurring->getLabel(), $date, $recurring->getAmountExclTax(), $recurring->getVat());
        $expense->recurring = $recurring;
        $expense->period = $date->format('Y-m');
        // Loyer, honoraires… au régime réel : la retenue à la source de la catégorie s'applique d'office
        if ('real' === $expense->cafe->getTaxRegime()) {
            $expense->setWithholdingRate($recurring->getCategory()->getWithholdingRate());
        }
        $expense->setDueDate($date);
        if (null !== $recurring->getPaymentMethod() && $recurring->isPaidAutomatically()) {
            $expense->markPaid($date, $recurring->getPaymentMethod());
        }

        return $expense;
    }

    public function getId(): ?int
    {
        return $this->id;
    }

    public function getCafe(): Cafe
    {
        return $this->cafe;
    }

    public function getCategory(): ExpenseCategory
    {
        return $this->category;
    }

    public function setCategory(ExpenseCategory $category): static
    {
        $this->category = $category;

        return $this;
    }

    public function getLabel(): string
    {
        return $this->label;
    }

    public function setLabel(string $label): static
    {
        $this->label = $label;

        return $this;
    }

    public function getIncurredOn(): \DateTimeImmutable
    {
        return $this->incurredOn;
    }

    public function setIncurredOn(\DateTimeImmutable $incurredOn): static
    {
        $this->incurredOn = $incurredOn;

        return $this;
    }

    public function getAmountExclTax(): int
    {
        return $this->amountExclTax;
    }

    public function getVat(): int
    {
        return $this->vat;
    }

    public function getAmountInclTax(): int
    {
        return $this->amountExclTax + $this->vat;
    }

    public function setAmounts(int $exclTax, int $vat): static
    {
        $this->amountExclTax = $exclTax;
        $this->vat = $vat;
        $this->setWithholdingRate($this->withholdingRate);

        return $this;
    }

    public function getSupplierName(): ?string
    {
        return $this->supplierName;
    }

    public function getSupplierTaxId(): ?string
    {
        return $this->supplierTaxId;
    }

    public function setSupplier(?string $name, ?string $taxId): static
    {
        $name = null === $name ? null : trim($name);
        $taxId = null === $taxId ? null : strtoupper(preg_replace('/\s+/', '', $taxId) ?? '');
        $this->supplierName = '' === $name ? null : $name;
        $this->supplierTaxId = '' === $taxId ? null : $taxId;

        return $this;
    }

    public function getReceipt(): ?string
    {
        return $this->receipt;
    }

    public function setReceipt(?string $key): static
    {
        $this->receipt = $key;

        return $this;
    }

    /** La TVA de cette dépense se déduit-elle ? Seulement avec la photo de la facture et le matricule du fournisseur. */
    public function hasVatProof(): bool
    {
        return $this->vatGrandfathered || (null !== $this->receipt && null !== $this->supplierTaxId);
    }

    /** TVA déductible : 0 sans facture ni matricule */
    public function getDeductibleVat(): int
    {
        return $this->hasVatProof() ? $this->vat : 0;
    }

    /** Coût pour le café : hors taxe, plus la TVA qui ne se déduit pas */
    public function getChargeAmount(): int
    {
        return $this->amountExclTax + $this->vat - $this->getDeductibleVat();
    }

    public function getOrigin(): ?string
    {
        return $this->origin;
    }

    public function setOrigin(?string $origin): static
    {
        $this->origin = $origin;

        return $this;
    }

    public function getWithholding(): int
    {
        return $this->withholding;
    }

    public function getWithholdingRate(): ?float
    {
        return $this->withholdingRate;
    }

    /** Retenue à la source : taux en %, montant arrondi au millime sur le TTC */
    public function setWithholdingRate(?float $rate): static
    {
        $this->withholdingRate = null === $rate || $rate <= 0 ? null : $rate;
        $this->withholding = null === $this->withholdingRate ? 0 : (int) round($this->getAmountInclTax() * $this->withholdingRate / 100);

        return $this;
    }

    /** Ce qui sort vraiment de la caisse ou de la banque : le TTC moins la retenue gardée pour l'État */
    public function getAmountPaid(): int
    {
        return $this->getAmountInclTax() - $this->withholding;
    }

    public function getRecurring(): ?RecurringExpense
    {
        return $this->recurring;
    }
}
