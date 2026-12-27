<?php

namespace App\Entity;

use Doctrine\ORM\Mapping as ORM;

/** Membre de l'équipe : planning et paie. */
#[ORM\Entity]
class Employee
{
    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: false, onDelete: 'CASCADE')]
    private Cafe $cafe;

    #[ORM\Column(length: 80)]
    private string $name;

    /** Poste : serveur, barman, caissier, cuisinier… */
    #[ORM\Column(length: 60, nullable: true)]
    private ?string $role = null;

    #[ORM\Column(length: 30, nullable: true)]
    private ?string $phone = null;

    /** Heures prévues au contrat par semaine, pour signaler les dépassements. */
    #[ORM\Column(nullable: true)]
    private ?int $weeklyHours = null;

    #[ORM\Column]
    private bool $active = true;

    /** Salaire mensuel convenu, en millimes : proposé chaque mois, à confirmer ou ajuster. */
    #[ORM\Column(nullable: true)]
    private ?int $monthlySalary = null;

    #[ORM\Column(type: 'date_immutable', nullable: true)]
    private ?\DateTimeImmutable $hiredOn = null;

    /** Jour où la fiche a été créée ; null pour les fiches d'avant ce suivi */
    #[ORM\Column(type: 'date_immutable', nullable: true)]
    private ?\DateTimeImmutable $addedOn = null;

    // --- Situation, prise en compte par la génération du planning ---

    #[ORM\Column(options: ['default' => 0])]
    private int $children = 0;

    /** Habite loin : pas d'ouverture très tôt ni de fermeture tard. */
    #[ORM\Column(options: ['default' => false])]
    private bool $livesFar = false;

    /** Service préféré : morning, afternoon, evening ou any. */
    #[ORM\Column(length: 10, options: ['default' => 'any'])]
    private string $preferredShift = 'any';

    /** Jours de repos souhaités (1 = lundi … 7 = dimanche). @var list<int> */
    #[ORM\Column(type: 'json', options: ['default' => '[]'])]
    private array $restDays = [];

    /** Postes que la personne sait tenir (Caissier, Serveur, Chicha…). Vide : n'importe lequel. @var list<string> */
    #[ORM\Column(type: 'json', options: ['default' => '[]'])]
    private array $posts = [];

    // --- Paie : bulletin selon les règles tunisiennes ---

    /**
     * Payé à la journée (millimes par jour, en net ou en brut comme le salaire) : l'usage dans les cafés.
     * Le salaire du mois suit alors les jours travaillés au planning ; le salaire mensuel de référence
     * (contrat, barème, CNSS) vaut ce montant × 26 jours.
     */
    #[ORM\Column(nullable: true)]
    private ?int $dailyRate = null;

    /** Versement du salaire : chaque mois (month) ou chaque semaine (week), l'usage dans beaucoup de cafés. */
    #[ORM\Column(length: 5, options: ['default' => 'month'])]
    private string $payFrequency = 'month';

    /** Salaire convenu exprimé en net (ce que la personne touche) ou en brut. */
    #[ORM\Column(length: 5, options: ['default' => 'net'])]
    private string $salaryBasis = 'net';

    /** Chef de famille : déduction de 300 DT par an sur l'impôt. */
    #[ORM\Column(options: ['default' => false])]
    private bool $headOfFamily = false;

    #[ORM\Column(length: 20, nullable: true)]
    private ?string $cnssNumber = null;

    /** Catégorie / qualification portée sur le bulletin (ex. « Serveur – catégorie 3 »). */
    #[ORM\Column(length: 80, nullable: true)]
    private ?string $category = null;

    /** Type de contrat : cdi, cdd, sivp, karama, other. */
    #[ORM\Column(length: 10, options: ['default' => 'cdi'])]
    private string $contractType = 'cdi';

    #[ORM\Column(type: 'date_immutable', nullable: true)]
    private ?\DateTimeImmutable $contractEnd = null;

    /** Indemnité de transport mensuelle (millimes), réduite au prorata des jours non payés. */
    #[ORM\Column(options: ['default' => 0])]
    private int $transportAllowance = 0;

    /** Prime de présence mensuelle (millimes), perdue s'il y a une absence non justifiée dans le mois. */
    #[ORM\Column(options: ['default' => 0])]
    private int $attendanceBonus = 0;

    /** Dernier jour travaillé (départ du salarié) */
    #[ORM\Column(type: 'date_immutable', nullable: true)]
    private ?\DateTimeImmutable $leftOn = null;

    /** Motif du départ (voir EXIT_REASONS) */
    #[ORM\Column(length: 20, nullable: true)]
    private ?string $exitReason = null;

    /** Indemnité compensatrice de préavis versée au départ (millimes) */
    #[ORM\Column(options: ['default' => 0])]
    private int $exitNoticePay = 0;

    /** Indemnité de licenciement versée au départ (millimes) */
    #[ORM\Column(options: ['default' => 0])]
    private int $exitSeverance = 0;

    public function __construct(Cafe $cafe, string $name)
    {
        $this->cafe = $cafe;
        $this->name = $name;
        $this->addedOn = new \DateTimeImmutable('today');
    }

    public function getId(): ?int { return $this->id; }
    public function getCafe(): Cafe { return $this->cafe; }
    public function getName(): string { return $this->name; }
    public function getRole(): ?string { return $this->role; }
    public function getPhone(): ?string { return $this->phone; }
    public function getWeeklyHours(): ?int { return $this->weeklyHours; }
    public function isActive(): bool { return $this->active; }

    public function getMonthlySalary(): ?int { return $this->monthlySalary; }
    public function getHiredOn(): ?\DateTimeImmutable { return $this->hiredOn; }

    /**
     * Jour à partir duquel son salaire est attendu dans Mhasbi : la date d'entrée ; sans elle, l'ajout de sa fiche,
     * pour ne pas réclamer la paie de mois où l'établissement ne se servait pas encore de Mhasbi.
     */
    public function getPayExpectedFrom(): \DateTimeImmutable
    {
        return $this->hiredOn ?? $this->addedOn ?? \DateTimeImmutable::createFromInterface($this->cafe->getCreatedAt())->setTime(0, 0);
    }

    public const SHIFT_KINDS = ['morning', 'afternoon', 'evening', 'any'];

    public function getChildren(): int { return $this->children; }
    public function livesFar(): bool { return $this->livesFar; }
    public function getPreferredShift(): string { return $this->preferredShift; }
    /** @return list<int> */
    public function getRestDays(): array { return $this->restDays; }

    /** @param list<int> $restDays */
    public function setSituation(int $children, bool $livesFar, string $preferredShift, array $restDays): void
    {
        $this->children = max(0, min(20, $children));
        $this->livesFar = $livesFar;
        $this->preferredShift = \in_array($preferredShift, self::SHIFT_KINDS, true) ? $preferredShift : 'any';
        $this->restDays = array_values(array_unique(array_filter(array_map('intval', $restDays), static fn (int $d) => $d >= 1 && $d <= 7)));
        sort($this->restDays);
    }

    /** @return list<string> */
    public function getPosts(): array
    {
        return $this->posts;
    }

    /** @param list<string> $posts */
    public function setPosts(array $posts): void
    {
        $clean = [];
        foreach ($posts as $p) {
            $p = trim(preg_replace('/\s+/u', ' ', (string) $p) ?? '');
            if ('' !== $p && mb_strlen($p) <= 40 && !\in_array(mb_strtolower($p), array_map('mb_strtolower', $clean), true)) {
                $clean[] = $p;
            }
        }
        $this->posts = \array_slice($clean, 0, 10);
    }

    /** Peut tenir ce poste : aucun poste indiqué, ou le poste est dans sa liste (sans tenir compte des majuscules). */
    public function canHold(?string $post): bool
    {
        if (null === $post || [] === $this->posts) {
            return true;
        }

        return \in_array(mb_strtolower($post), array_map('mb_strtolower', $this->posts), true);
    }

    public function getSalaryBasis(): string { return $this->salaryBasis; }
    public function isHeadOfFamily(): bool { return $this->headOfFamily; }
    public function getCnssNumber(): ?string { return $this->cnssNumber; }

    public function setPayslipDetails(string $salaryBasis, bool $headOfFamily, ?string $cnssNumber): void
    {
        $this->salaryBasis = 'gross' === $salaryBasis ? 'gross' : 'net';
        $this->headOfFamily = $headOfFamily;
        $this->cnssNumber = null === $cnssNumber || '' === trim($cnssNumber) ? null : trim($cnssNumber);
    }

    public function getDailyRate(): ?int { return $this->dailyRate; }

    public function isPaidByDay(): bool { return null !== $this->dailyRate; }

    public function getPayFrequency(): string { return $this->payFrequency; }

    public function isPaidWeekly(): bool { return 'week' === $this->payFrequency; }

    public function setPayFrequency(string $frequency): void
    {
        $this->payFrequency = 'week' === $frequency ? 'week' : 'month';
    }

    /** Payé à la journée : le salaire mensuel de référence suit (× 26 jours). Null : payé au mois. */
    public function setDailyRate(?int $dailyRate): void
    {
        $this->dailyRate = null === $dailyRate || $dailyRate <= 0 ? null : $dailyRate;
        if (null !== $this->dailyRate) {
            $this->monthlySalary = $this->dailyRate * \App\Service\Payroll\TunisianPayroll::WORKING_DAYS;
        }
    }

    public function setContract(?int $monthlySalary, ?\DateTimeImmutable $hiredOn): void
    {
        $this->monthlySalary = $monthlySalary;
        $this->hiredOn = $hiredOn;
    }

    public function update(string $name, ?string $role, ?string $phone, ?int $weeklyHours, bool $active): void
    {
        // Salarié parti remis dans l'équipe : son départ est annulé
        if ($active && !$this->active && null !== $this->leftOn) {
            $this->cancelDeparture();
        }
        $this->name = $name;
        $this->role = $role;
        $this->phone = $phone;
        $this->weeklyHours = $weeklyHours;
        $this->active = $active;
    }

    /** Motifs de départ (solde de tout compte) */
    public const EXIT_REASONS = [
        'resignation' => 'Démission',
        'end_cdd' => 'Fin du contrat à durée déterminée',
        'dismissal' => 'Licenciement',
        'trial' => 'Fin de la période d\'essai',
        'agreement' => 'Rupture d\'un commun accord',
        'other' => 'Autre motif',
    ];

    public function getLeftOn(): ?\DateTimeImmutable { return $this->leftOn; }
    public function getExitReason(): ?string { return $this->exitReason; }
    public function getExitNoticePay(): int { return $this->exitNoticePay; }
    public function getExitSeverance(): int { return $this->exitSeverance; }

    /** Départ du salarié : dernier jour travaillé, motif, préavis payé et indemnité de licenciement (millimes). Il quitte l'équipe. */
    public function recordDeparture(\DateTimeImmutable $leftOn, string $reason, int $noticePay, int $severance): void
    {
        $this->leftOn = $leftOn;
        $this->exitReason = isset(self::EXIT_REASONS[$reason]) ? $reason : 'other';
        $this->exitNoticePay = max(0, $noticePay);
        $this->exitSeverance = max(0, $severance);
        $this->active = false;
    }

    /** Départ annulé : le salarié revient dans l'équipe. */
    public function cancelDeparture(): void
    {
        $this->leftOn = null;
        $this->exitReason = null;
        $this->exitNoticePay = 0;
        $this->exitSeverance = 0;
        $this->active = true;
    }

    public const CONTRACTS = ['cdi' => 'CDI', 'cdd' => 'CDD', 'sivp' => 'SIVP (stage)', 'karama' => 'Contrat Karama', 'other' => 'Autre'];

    public function getCategory(): ?string { return $this->category; }
    public function getContractType(): string { return $this->contractType; }
    public function getContractEnd(): ?\DateTimeImmutable { return $this->contractEnd; }
    public function getTransportAllowance(): int { return $this->transportAllowance; }
    public function getAttendanceBonus(): int { return $this->attendanceBonus; }

    /** Fin de la période d'essai : une alerte prévient quelques jours avant. */
    #[ORM\Column(type: 'date_immutable', nullable: true)]
    private ?\DateTimeImmutable $trialEnd = null;

    /** Prochain certificat médical ou visite médicale à faire (personnel qui touche les aliments, médecine du travail). */
    #[ORM\Column(type: 'date_immutable', nullable: true)]
    private ?\DateTimeImmutable $medicalDue = null;

    public function getTrialEnd(): ?\DateTimeImmutable { return $this->trialEnd; }
    public function getMedicalDue(): ?\DateTimeImmutable { return $this->medicalDue; }

    public function setFollowUp(?\DateTimeImmutable $trialEnd, ?\DateTimeImmutable $medicalDue): void
    {
        $this->trialEnd = $trialEnd;
        $this->medicalDue = $medicalDue;
    }

    public function setHrDetails(?string $category, string $contractType, ?\DateTimeImmutable $contractEnd, int $transportAllowance, int $attendanceBonus): void
    {
        $this->category = null === $category || '' === trim($category) ? null : trim($category);
        $this->contractType = isset(self::CONTRACTS[$contractType]) ? $contractType : 'cdi';
        $this->contractEnd = 'cdi' === $this->contractType ? null : $contractEnd;
        $this->transportAllowance = max(0, $transportAllowance);
        $this->attendanceBonus = max(0, $attendanceBonus);
    }
}
