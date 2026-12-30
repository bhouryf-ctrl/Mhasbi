<?php

namespace App\Entity;

use App\Enum\BusinessType;
use App\Enum\ValuationMethod;
use App\Repository\CafeRepository;
use Doctrine\ORM\Mapping as ORM;

/**
 * Un café client : l'unité d'isolation des données.
 * Toute entité métier est rattachée à un café, directement ou par son parent.
 */
#[ORM\Entity(repositoryClass: CafeRepository::class)]
class Cafe
{
    #[ORM\Id]
    #[ORM\GeneratedValue]
    #[ORM\Column]
    private ?int $id = null;

    #[ORM\Column(length: 120)]
    private string $name;

    /** Jeton public du menu QR : stable, non devinable, indépendant du nom. */
    #[ORM\Column(length: 32, unique: true)]
    private string $menuToken;

    #[ORM\Column(length: 10, enumType: ValuationMethod::class)]
    private ValuationMethod $valuationMethod = ValuationMethod::Fifo;

    /** Régime fiscal : real (régime réel, TVA déclarée chaque mois) ou flat (forfaitaire) ; null = pas indiqué */
    #[ORM\Column(length: 5, nullable: true)]
    private ?string $taxRegime = null;

    public function getTaxRegime(): ?string
    {
        return $this->taxRegime;
    }

    /** Forme de l'exploitant : individual (personne physique) ou company (société) ; null = pas encore dit. Les dates des déclarations en dépendent. */
    #[ORM\Column(length: 12, nullable: true)]
    private ?string $legalForm = null;

    /** Impôt sur le revenu ou sur les sociétés de l'an passé (millimes), donné par le comptable : base des acomptes provisionnels */
    #[ORM\Column(nullable: true)]
    private ?int $lastYearTax = null;

    public function getLegalForm(): ?string
    {
        return $this->legalForm;
    }

    public function setLegalForm(?string $form): static
    {
        $this->legalForm = \in_array($form, ['individual', 'company'], true) ? $form : null;

        return $this;
    }

    public function getLastYearTax(): ?int
    {
        return $this->lastYearTax;
    }

    public function setLastYearTax(?int $tax): static
    {
        $this->lastYearTax = null === $tax || $tax <= 0 ? null : $tax;

        return $this;
    }

    /** Taux de TVA des ventes, donné aux nouveaux articles (en %) ; null = pas encore choisi */
    #[ORM\Column(type: 'smallint', nullable: true)]
    private ?int $salesVatRate = null;

    public function getSalesVatRate(): ?int
    {
        return $this->salesVatRate;
    }

    public function setSalesVatRate(?int $rate): static
    {
        if (null !== $rate && !\in_array($rate, [0, 7, 13, 19], true)) {
            throw new \App\Exception\BusinessRuleException(['Taux de TVA attendu : 0, 7, 13 ou 19 %.']);
        }
        $this->salesVatRate = $rate;

        return $this;
    }

    public function setTaxRegime(?string $regime): static
    {
        $this->taxRegime = \in_array($regime, ['real', 'flat'], true) ? $regime : null;

        return $this;
    }

    #[ORM\Column(length: 20, enumType: BusinessType::class)]
    private BusinessType $businessType = BusinessType::Cafe;

    #[ORM\Column]
    private \DateTimeImmutable $createdAt;

    /** Soldes de départ saisis par le gérant, en millimes, à la date d'ouverture de la trésorerie. */
    #[ORM\Column]
    private int $openingCash = 0;

    #[ORM\Column]
    private int $openingBank = 0;

    #[ORM\Column(type: 'date_immutable', nullable: true)]
    private ?\DateTimeImmutable $treasuryStartsOn = null;

    /** Commission de la banque sur les paiements par carte, en centièmes de pour cent (150 : 1,5 %) ; null : pas indiquée */
    #[ORM\Column(nullable: true)]
    private ?int $cardFeeRate = null;

    /** Extension « Comptage des ventes » : activée par le propriétaire, ouverte aux comptes choisis. */
    #[ORM\Column(options: ['default' => false])]
    private bool $salesCountEnabled = false;

    /** @var list<int> comptes (gérant, employés) autorisés à compter les ventes ; le propriétaire l'est toujours */
    #[ORM\Column(type: 'json', options: ['default' => '[]'])]
    private array $salesCountAccounts = [];

    /** @var list<int>|null employés autorisés à la caisse ; null : toute l'équipe (gérant et propriétaire toujours) */
    #[ORM\Column(type: 'json', nullable: true)]
    private ?array $tillAccounts = null;

    /** Heure de fin de la journée de vente (0 à 6) : à 4, une vente à 2 h du matin compte pour la veille */
    #[ORM\Column(type: 'smallint', options: ['default' => 0])]
    private int $dayEndsAt = 4;

    /** Fond de caisse laissé chaque jour dans le tiroir (millimes), proposé au comptage */
    #[ORM\Column(options: ['default' => 0])]
    private int $cashFloat = 0;

    /** Le gérant voit l'argent (bilan du mois, banque et caisse, export comptable) : choix du propriétaire. */
    #[ORM\Column(options: ['default' => true])]
    private bool $managerSeesMoney = true;

    public const TIPS_TO_SERVER = 'server';
    public const TIPS_TO_TEAM = 'team';
    public const TIPS_CASH = 'cash';
    public const TIPS_PAYSLIP = 'payslip';

    /** Pourboires de la caisse : au serveur qui ferme la caisse, ou partagés entre l'équipe du jour */
    #[ORM\Column(length: 10, options: ['default' => 'team'])]
    private string $tipsTo = self::TIPS_TO_TEAM;

    /** Pourboires donnés en espèces à la clôture, ou ajoutés à la paie du mois */
    #[ORM\Column(length: 10, options: ['default' => 'cash'])]
    private string $tipsPayout = self::TIPS_CASH;

    /** Un article dont le stock est vide se grise tout seul sur la carte : choix du propriétaire. */
    #[ORM\Column(options: ['default' => false])]
    private bool $stockHidesArticles = false;

    public function stockHidesArticles(): bool
    {
        return $this->stockHidesArticles;
    }

    public function setStockHidesArticles(bool $hides): static
    {
        $this->stockHidesArticles = $hides;

        return $this;
    }

    /** Les employés font la fin de service (restant et casse) : choix du propriétaire. */
    #[ORM\Column(options: ['default' => false])]
    private bool $staffHandover = false;

    /** @var list<string> fonctionnalités fermées par l'éditeur (back-office) ; vide = tout est ouvert */
    #[ORM\Column(type: 'json', options: ['default' => '[]'])]
    private array $disabledFeatures = [];

    /** Mode de vente choisi par le propriétaire : count (comptage), tables (tables et QR code), register (caisse), room (les deux) ou ticket (l'établissement a déjà sa caisse) ; null = pas encore choisi, rien n'est masqué */
    #[ORM\Column(length: 10, nullable: true)]
    private ?string $salesMode = null;

    /** Famille choisie par le propriétaire pour des catégories de la carte : clé de catégorie => Cuisine, Boissons ou Autres */
    #[ORM\Column(type: 'json', options: ['default' => '{}'])]
    private array $categoryFamilies = [];

    /** Réglages des réservations (voir RESERVATION_DEFAULTS) ; vide = réglages par défaut */
    #[ORM\Column(type: 'json', options: ['default' => '{}'])]
    private array $reservationSettings = [];

    /** Réservations : carte en ligne ouverte aux demandes, taille de groupe, durée gardée, heures, jours à l'avance, délai minimum */
    // Jours fermés (1 = lundi … 7 = dimanche), dates fermées (AAAA-MM-JJ), heures pendant le Ramadan (dates du calendrier tunisien)
    public const RESERVATION_DEFAULTS = ['online' => true, 'maxPartySize' => 12, 'durationMinutes' => 90, 'openFrom' => '12:00', 'openTo' => '23:00', 'daysAhead' => 30, 'noticeMinutes' => 60, 'maxCovers' => 0,
        'closedWeekdays' => [], 'closedDates' => [], 'ramadanFrom' => null, 'ramadanTo' => null, 'autoReminders' => true,
        // Le client choisit sa table sur le plan : ouvert par le gérant, une fois son plan prêt
        'chooseTable' => false];

    /** @var list<array{type: string, x: float, y: float, w: float, h: float}> repères du plan de salle : entrée, bar, terrasse… */
    #[ORM\Column(type: 'json', options: ['default' => '[]'])]
    private array $floorLandmarks = [];

    /** @var list<array{id: int, name: string, outdoor: bool, walls?: list<array{float, float}>, facade?: bool}> plans de l'établissement ; vide : un seul, l'intérieur */
    #[ORM\Column(type: 'json', options: ['default' => '[]'])]
    private array $floorPlans = [];

    /** @var list<array{id: string, name: string, days: list<int>, from: string, to: string, percent: int, categories: list<string>, articles: list<int>}> prix selon l'heure (TimedPrices) */
    #[ORM\Column(type: 'json', options: ['default' => '[]'])]
    private array $priceRules = [];

    /** @var array{}|array{cups: array<int, int>, express: int} machine à café : cafés comptés par article ; vide : pas encore réglé */
    #[ORM\Column(type: 'json', options: ['default' => '[]'])]
    private array $coffeeMachine = [];

    /** Version des réglages par défaut déjà appliqués (voir CafeDefaults) : ne les réapplique pas à chaque démarrage. */
    #[ORM\Column(options: ['default' => 0])]
    private int $defaultsVersion = 0;

    /** Formule d'abonnement en cours (essai compris) ; sans formule active, seuls les écrans de base restent ouverts. */
    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?Plan $plan = null;

    /**
     * Fonctions gardées par un client quand sa formule change de contenu : code de la formule => fonctions.
     * Elles valent tant qu'il est à cette formule, renouvellements compris.
     *
     * @var array<string, list<string>>
     */
    #[ORM\Column(type: 'json', options: ['default' => '{}'])]
    private array $keptFeatures = [];

    /** Dernier jour couvert par la formule (inclus) */
    #[ORM\Column(type: 'date_immutable', nullable: true)]
    private ?\DateTimeImmutable $planEndsOn = null;

    /** Essai gratuit plutôt qu'abonnement payé */
    #[ORM\Column(options: ['default' => false])]
    private bool $planTrial = false;

    /**
     * Formule déjà payée qui prend le relais à la fin de la formule en cours : payée pendant l'essai
     * (l'essai n'est pas perdu) ou formule moins chère choisie avant la fin de la formule payée.
     */
    #[ORM\ManyToOne]
    #[ORM\JoinColumn(nullable: true, onDelete: 'SET NULL')]
    private ?Plan $nextPlan = null;

    #[ORM\Column(type: 'date_immutable', nullable: true)]
    private ?\DateTimeImmutable $nextPlanStartsOn = null;

    #[ORM\Column(type: 'date_immutable', nullable: true)]
    private ?\DateTimeImmutable $nextPlanEndsOn = null;

    /** Matricule fiscal, imprimé sur les tickets des commandes express */
    #[ORM\Column(length: 30, nullable: true)]
    private ?string $taxId = null;

    /** Adresse du café, portée sur les bulletins et les attestations. */
    #[ORM\Column(length: 200, nullable: true)]
    private ?string $address = null;

    /** Numéro d'affiliation employeur à la CNSS. */
    #[ORM\Column(length: 30, nullable: true)]
    private ?string $employerCnss = null;

    /** Taux accident du travail propre au café (ex. 0.005 pour 0,5 %) ; vide = taux moyen. */
    #[ORM\Column(nullable: true)]
    private ?float $workAccidentRate = null;

    /**
     * Barème de la convention collective saisi par le propriétaire : catégories, salaire minimum brut et primes (millimes).
     *
     * @var list<array{code: string, label: string, minGross: int, transportAllowance: int, attendanceBonus: int}>|null
     */
    #[ORM\Column(type: 'json', nullable: true)]
    private ?array $salaryGrid = null;

    /** @var list<array{since: string, label: string, rates: array<string, mixed>, savedAt: string, savedBy: string|null}>|null taux de paie saisis par le propriétaire, chacun à partir de son mois */
    #[ORM\Column(type: 'json', nullable: true)]
    private ?array $payrollRates = null;

    /** Emplacement de l'établissement (GPS) : la commande depuis la table n'est possible que sur place */
    #[ORM\Column(nullable: true)]
    private ?float $latitude = null;

    #[ORM\Column(nullable: true)]
    private ?float $longitude = null;

    /**
     * Contrôle du pointage des employés : none (libre), code (code affiché au café),
     * position (téléphone sur place), any (l'un ou l'autre).
     */
    #[ORM\Column(length: 10, options: ['default' => 'none'])]
    private string $clockCheck = 'none';

    /** Secret du code de pointage (jamais montré : il sert à calculer le code de la minute) */
    #[ORM\Column(length: 64, nullable: true)]
    private ?string $clockSecret = null;

    /** Carte de fidélité : ouverte, visites ou montant, seuil, prix le plus haut de l'article offert ; vide : jamais réglée */
    #[ORM\Column(type: 'json', options: ['default' => '{}'])]
    private array $loyaltyProgram = [];

    /** Résumé du soir sur WhatsApp : activé, heure, numéros, langue, éléments, seulement en cas d'alerte */
    #[ORM\Column(type: 'json', options: ['default' => '{}'])]
    private array $eveningSummary = [];

    public function __construct(string $name, BusinessType $businessType = BusinessType::Cafe)
    {
        $this->name = $name;
        $this->businessType = $businessType;
        $this->menuToken = bin2hex(random_bytes(16));
        $this->createdAt = new \DateTimeImmutable();
    }

    public function getId(): ?int
    {
        return $this->id;
    }

    public function getName(): string
    {
        return $this->name;
    }

    public function setName(string $name): static
    {
        $this->name = $name;

        return $this;
    }

    public function getMenuToken(): string
    {
        return $this->menuToken;
    }

    public function getValuationMethod(): ValuationMethod
    {
        return $this->valuationMethod;
    }

    public function setValuationMethod(ValuationMethod $valuationMethod): static
    {
        $this->valuationMethod = $valuationMethod;

        return $this;
    }

    public function getBusinessType(): BusinessType
    {
        return $this->businessType;
    }

    public function setBusinessType(BusinessType $businessType): static
    {
        $this->businessType = $businessType;

        return $this;
    }

    public function getCreatedAt(): \DateTimeImmutable
    {
        return $this->createdAt;
    }

    public function getOpeningCash(): int
    {
        return $this->openingCash;
    }

    public function getOpeningBank(): int
    {
        return $this->openingBank;
    }

    /** Date à partir de laquelle la trésorerie est suivie (la veille de la première journée comptée). */
    public function getTreasuryStartsOn(): \DateTimeImmutable
    {
        return $this->treasuryStartsOn ?? \DateTimeImmutable::createFromInterface($this->createdAt)->setTime(0, 0);
    }

    public function getCardFeeRate(): ?int
    {
        return $this->cardFeeRate;
    }

    public function setCardFeeRate(?int $rate): static
    {
        $this->cardFeeRate = $rate;

        return $this;
    }

    public function setTreasuryOpening(int $cash, int $bank, \DateTimeImmutable $startsOn): static
    {
        $this->openingCash = $cash;
        $this->openingBank = $bank;
        $this->treasuryStartsOn = $startsOn;

        return $this;
    }

    public function isSalesCountEnabled(): bool
    {
        return $this->salesCountEnabled;
    }

    /** @return list<int> */
    public function getSalesCountAccounts(): array
    {
        return $this->salesCountAccounts;
    }

    /** @param list<int> $accountIds */
    public function setSalesCount(bool $enabled, array $accountIds): static
    {
        $this->salesCountEnabled = $enabled;
        $this->salesCountAccounts = array_values(array_unique(array_map('intval', $accountIds)));

        return $this;
    }

    public function managerSeesMoney(): bool
    {
        return $this->managerSeesMoney;
    }

    public function setManagerSeesMoney(bool $sees): static
    {
        $this->managerSeesMoney = $sees;

        return $this;
    }

    public function getTipsTo(): string { return $this->tipsTo; }

    public function getTipsPayout(): string { return $this->tipsPayout; }

    public function setTips(?string $to, ?string $payout): void
    {
        if (null !== $to) {
            $this->tipsTo = self::TIPS_TO_SERVER === $to ? self::TIPS_TO_SERVER : self::TIPS_TO_TEAM;
        }
        if (null !== $payout) {
            $this->tipsPayout = self::TIPS_PAYSLIP === $payout ? self::TIPS_PAYSLIP : self::TIPS_CASH;
        }
    }

    public function isStaffHandover(): bool
    {
        return $this->staffHandover;
    }

    public function setStaffHandover(bool $open): static
    {
        $this->staffHandover = $open;

        return $this;
    }

    /** Le compte peut-il voir l'argent du mois ? Le propriétaire toujours, le gérant si le propriétaire le veut. */
    public function showsMoneyTo(User $user): bool
    {
        return match ($user->getRole()) {
            \App\Enum\AccountRole::Owner => true,
            \App\Enum\AccountRole::Manager => $this->managerSeesMoney,
            default => false,
        };
    }

    /** Le compte peut-il faire la fin de service ? L'équipe de gestion toujours, les employés si le propriétaire l'ouvre. */
    public function allowsHandover(User $user): bool
    {
        return \App\Enum\AccountRole::Employee !== $user->getRole() || $this->staffHandover;
    }

    /** @return list<int>|null */
    public function getTillAccounts(): ?array
    {
        return $this->tillAccounts;
    }

    /** @param list<int>|null $accountIds null : toute l'équipe */
    public function setTillAccounts(?array $accountIds): static
    {
        $this->tillAccounts = null === $accountIds ? null : array_values(array_unique(array_map('intval', $accountIds)));

        return $this;
    }

    /** Le compte peut-il encaisser ? Gérant et propriétaire toujours ; un employé si le propriétaire l'a choisi. */
    public function allowsTill(User $user): bool
    {
        return \App\Enum\AccountRole::Employee !== $user->getRole() || null === $this->tillAccounts || \in_array($user->getId(), $this->tillAccounts, true);
    }

    public function getDayEndsAt(): int
    {
        return $this->dayEndsAt;
    }

    public function setDayEndsAt(int $hour): static
    {
        if ($hour < 0 || $hour > 6) {
            throw new \App\Exception\BusinessRuleException(['Fin de journée attendue : entre minuit et 6 h du matin.']);
        }
        $this->dayEndsAt = $hour;

        return $this;
    }

    /** Journée de vente en cours : avant l'heure de fin de journée, la nuit compte pour la veille. */
    public function businessDay(?\DateTimeImmutable $now = null): \DateTimeImmutable
    {
        $now ??= new \DateTimeImmutable();
        $day = $now->setTime(0, 0);

        return (int) $now->format('G') < $this->dayEndsAt ? $day->modify('-1 day') : $day;
    }

    /** Début de la journée de vente en cours (ex. hier 4 h quand il est 1 h 30). */
    public function businessDayStart(?\DateTimeImmutable $now = null): \DateTimeImmutable
    {
        return $this->businessDay($now)->setTime($this->dayEndsAt, 0);
    }

    public function getCashFloat(): int
    {
        return $this->cashFloat;
    }

    public function setCashFloat(int $millimes): static
    {
        $this->cashFloat = max(0, $millimes);

        return $this;
    }

    /** Le compte peut-il saisir le comptage des ventes ? */
    public function allowsSalesCount(User $user): bool
    {
        return $this->salesCountEnabled && $this->hasFeature(\App\Enum\Feature::SalesCount)
            && (\App\Enum\AccountRole::Owner === $user->getRole() || \in_array($user->getId(), $this->salesCountAccounts, true));
    }

    /** Ouverte : existe pour l'activité, comprise dans la formule active, et pas fermée par l'éditeur. */
    public function hasFeature(\App\Enum\Feature $feature): bool
    {
        return $feature->existsFor($this->businessType) && !$this->isClosedByEditor($feature) && !$this->isHiddenBySalesMode($feature) && $this->isPlanActive() && $this->receives($this->getPlan(), $feature);
    }

    /** Ce que cette formule ouvre à cet établissement : son contenu pour l'activité, plus ce que le client a gardé. */
    public function receives(Plan $plan, \App\Enum\Feature $feature): bool
    {
        return $feature->existsFor($this->businessType)
            && ($plan->includes($feature, $this->businessType) || \in_array($feature->value, $this->keptFeatures[$plan->getCode()] ?? [], true));
    }

    /** @param list<\App\Enum\Feature> $features */
    public function keepFeatures(Plan $plan, array $features): static
    {
        $this->keptFeatures[$plan->getCode()] = array_map(static fn (\App\Enum\Feature $f) => $f->value, $features);

        return $this;
    }

    /**
     * room : « Salle et caisse » (restaurants) : commandes des tables et caisse ensemble.
     * ticket : l'établissement a déjà sa caisse ; il compte ses ventes, et le ticket final de la caisse vérifie ce comptage.
     */
    public const SALES_MODES = ['count', 'tables', 'register', 'room', 'ticket'];

    /** @return list<array{type: string, x: float, y: float, w: float, h: float, plan?: int}> sans « plan » : le premier */
    public function getFloorLandmarks(): array
    {
        return $this->floorLandmarks;
    }

    /** @param list<array{type: string, x: float, y: float, w: float, h: float}> $landmarks */
    public function setFloorLandmarks(array $landmarks): static
    {
        $this->floorLandmarks = array_values($landmarks);

        return $this;
    }

    /** @return array{}|array{cups: array<int, int>, express: int} */
    public function getCoffeeMachine(): array
    {
        return $this->coffeeMachine;
    }

    /** @param array{cups: array<int, int>, express: int} $settings */
    public function setCoffeeMachine(array $settings): static
    {
        $this->coffeeMachine = $settings;

        return $this;
    }

    /** @return list<array{id: string, name: string, days: list<int>, from: string, to: string, percent: int, categories: list<string>, articles: list<int>}> */
    public function getPriceRules(): array
    {
        return $this->priceRules;
    }

    /** @param list<array{id: string, name: string, days: list<int>, from: string, to: string, percent: int, categories: list<string>, articles: list<int>}> $rules */
    public function setPriceRules(array $rules): static
    {
        $this->priceRules = $rules;

        return $this;
    }

    /** @return non-empty-list<array{id: int, name: string, outdoor: bool, walls?: list<array{float, float}>, facade?: bool}> le plan 1 existe toujours */
    public function getFloorPlans(): array
    {
        return [] === $this->floorPlans ? [['id' => DiningTable::FIRST_PLAN, 'name' => 'Intérieur', 'outdoor' => false]] : $this->floorPlans;
    }

    /** @param list<array{id: int, name: string, outdoor: bool, walls?: list<array{float, float}>, facade?: bool}> $plans */
    public function setFloorPlans(array $plans): static
    {
        $this->floorPlans = array_values($plans);

        return $this;
    }

    /** @return array{online: bool, maxPartySize: int, durationMinutes: int, openFrom: string, openTo: string, daysAhead: int, noticeMinutes: int} */
    public function getReservationSettings(): array
    {
        return array_intersect_key($this->reservationSettings, self::RESERVATION_DEFAULTS) + self::RESERVATION_DEFAULTS;
    }

    /** @param array<string, mixed> $settings */
    /** @return array<string, string> */
    public function getCategoryFamilies(): array
    {
        return $this->categoryFamilies;
    }

    /** @param array<string, string> $families */
    public function setCategoryFamilies(array $families): static
    {
        $this->categoryFamilies = $families;

        return $this;
    }

    public function setReservationSettings(array $settings): static
    {
        $this->reservationSettings = array_intersect_key($settings, self::RESERVATION_DEFAULTS) + $this->getReservationSettings();

        return $this;
    }

    /**
     * Mode de vente en cours. Un choix fait avec les tables, dans une activité qui n'en a pas, devient la caisse
     * (« Salle et caisse ») ou aucun choix (« Tables ») : l'établissement garde toujours une façon de noter ses ventes.
     */
    public function getSalesMode(): ?string
    {
        if (\in_array($this->salesMode, ['tables', 'room'], true) && !\App\Enum\Feature::ExpressOrder->existsFor($this->businessType)) {
            return 'room' === $this->salesMode ? 'register' : null;
        }

        return $this->salesMode;
    }

    public function setSalesMode(?string $mode): static
    {
        $this->salesMode = \in_array($mode, self::SALES_MODES, true) ? $mode : null;

        return $this;
    }

    /** Masquée parce que le propriétaire a choisi un autre mode de vente */
    public function isHiddenBySalesMode(\App\Enum\Feature $feature): bool
    {
        $mode = $feature->salesMode();

        $chosen = $this->getSalesMode();
        if ('room' === $chosen && \in_array($mode, ['tables', 'register'], true)) {
            return false;
        }

        // Avec sa propre caisse, on compte les ventes comme en « Comptage »
        if ('ticket' === $chosen && 'count' === $mode) {
            return false;
        }

        return null !== $mode && null !== $chosen && $mode !== $chosen;
    }

    /** Mode de vente que la formule permet (sans tenir compte du mode choisi) */
    public function allowsSalesMode(string $mode): bool
    {
        if ('ticket' === $mode) {
            return true;
        }
        if ('room' === $mode) {
            return $this->allowsSalesMode('tables') && $this->allowsSalesMode('register');
        }
        foreach (\App\Enum\Feature::cases() as $f) {
            if ($f->salesMode() === $mode) {
                return $this->isIncluded($f);
            }
        }

        return false;
    }

    /** Comme hasFeature, sans tenir compte du mode de vente choisi */
    private function isIncluded(\App\Enum\Feature $feature): bool
    {
        return $feature->existsFor($this->businessType) && !$this->isClosedByEditor($feature) && $this->isPlanActive() && $this->receives($this->getPlan(), $feature);
    }

    /**
     * Plan de salle et QR codes des tables : pour les réservations, ou pour les commandes à table
     * même si un autre mode de vente est choisi (un café qui compte ses ventes prépare ses tables).
     */
    public function managesTables(): bool
    {
        return $this->hasFeature(\App\Enum\Feature::Reservations) || $this->isIncluded(\App\Enum\Feature::ExpressOrder);
    }

    /** Fermée dans le back-office, quelle que soit la formule */
    public function isClosedByEditor(\App\Enum\Feature $feature): bool
    {
        return \in_array($feature->value, $this->disabledFeatures, true);
    }

    /** @return list<string> fonctionnalités qu'une autre formule ouvrirait (ni celles fermées par l'éditeur, ni celles d'une autre activité) */
    public function getLockedFeatures(): array
    {
        $locked = [];
        foreach (\App\Enum\Feature::cases() as $f) {
            if ($f->existsFor($this->businessType) && !$this->isClosedByEditor($f) && !$this->isHiddenBySalesMode($f) && !$this->hasFeature($f)) {
                $locked[] = $f->value;
            }
        }

        return $locked;
    }

    public function isPlanActive(?\DateTimeImmutable $today = null): bool
    {
        $today ??= new \DateTimeImmutable('today');
        $this->settle($today);

        return null !== $this->plan && null !== $this->planEndsOn && $this->planEndsOn >= $today;
    }

    /** Jours où l'on peut encore saisir (écrans de base) après la fin de la formule ou de l'essai */
    public const GRACE_DAYS = 15;

    /** Premier jour en consultation seule, une fois la formule finie ; null tant qu'elle court ou sans formule. */
    public function getReadOnlyFrom(?\DateTimeImmutable $today = null): ?\DateTimeImmutable
    {
        return $this->isPlanActive($today) || null === $this->plan ? null : $this->planEndsOn?->modify(sprintf('+%d days', self::GRACE_DAYS + 1));
    }

    /** Consultation seule : les données restent visibles, plus rien ne se saisit jusqu'au paiement d'une formule. */
    public function isReadOnly(?\DateTimeImmutable $today = null): bool
    {
        $from = $this->getReadOnlyFrom($today);

        return null !== $from && $from <= ($today ?? new \DateTimeImmutable('today'));
    }

    public function getPlan(): ?Plan
    {
        $this->settle();

        return $this->plan;
    }

    public function getPlanEndsOn(): ?\DateTimeImmutable
    {
        $this->settle();

        return $this->planEndsOn;
    }

    public function isPlanTrial(): bool
    {
        $this->settle();

        return $this->planTrial;
    }

    /** Change la formule en cours (back-office ou paiement) ; la formule prévue ensuite reste prévue. */
    public function setPlan(?Plan $plan, ?\DateTimeImmutable $endsOn, bool $trial = false): static
    {
        $this->plan = $plan;
        $this->planEndsOn = null === $plan ? null : $endsOn;
        $this->planTrial = null !== $plan && $trial;

        return $this;
    }

    public function getNextPlan(): ?Plan
    {
        $this->settle();

        return $this->nextPlan;
    }

    public function getNextPlanStartsOn(): ?\DateTimeImmutable
    {
        return null === $this->getNextPlan() ? null : $this->nextPlanStartsOn;
    }

    public function getNextPlanEndsOn(): ?\DateTimeImmutable
    {
        return null === $this->getNextPlan() ? null : $this->nextPlanEndsOn;
    }

    public function setNextPlan(?Plan $plan, ?\DateTimeImmutable $startsOn = null, ?\DateTimeImmutable $endsOn = null): static
    {
        $this->nextPlan = $plan;
        $this->nextPlanStartsOn = null === $plan ? null : $startsOn;
        $this->nextPlanEndsOn = null === $plan ? null : $endsOn;

        return $this;
    }

    /** Le jour venu (ou dès que la formule en cours est finie), la formule prévue devient la formule en cours. */
    private function settle(?\DateTimeImmutable $today = null): void
    {
        $today ??= new \DateTimeImmutable('today');
        if (null === $this->nextPlan || null === $this->nextPlanStartsOn
            || ($this->nextPlanStartsOn > $today && null !== $this->planEndsOn && $this->planEndsOn >= $today)) {
            return;
        }
        $this->plan = $this->nextPlan;
        $this->planEndsOn = $this->nextPlanEndsOn;
        $this->planTrial = false;
        $this->nextPlan = null;
        $this->nextPlanStartsOn = null;
        $this->nextPlanEndsOn = null;
    }

    /** @return array<string, bool> chaque fonctionnalité => ouverte ? */
    public function getFeatures(): array
    {
        $map = [];
        foreach (\App\Enum\Feature::cases() as $f) {
            $map[$f->value] = $this->hasFeature($f);
        }

        return $map;
    }

    public function setFeature(\App\Enum\Feature $feature, bool $open): static
    {
        $disabled = array_values(array_diff($this->disabledFeatures, [$feature->value]));
        $this->disabledFeatures = $open ? $disabled : [...$disabled, $feature->value];

        return $this;
    }

    public function getDefaultsVersion(): int
    {
        return $this->defaultsVersion;
    }

    public function setDefaultsVersion(int $version): static
    {
        $this->defaultsVersion = $version;

        return $this;
    }

    public function getTaxId(): ?string
    {
        return $this->taxId;
    }

    public function setTaxId(?string $taxId): static
    {
        $taxId = null === $taxId ? null : trim($taxId);
        $this->taxId = '' === $taxId ? null : $taxId;

        return $this;
    }

    public function getLatitude(): ?float
    {
        return $this->latitude;
    }

    public function getLongitude(): ?float
    {
        return $this->longitude;
    }

    public function hasLocation(): bool
    {
        return null !== $this->latitude && null !== $this->longitude;
    }

    /** Emplacement GPS, ou null pour le retirer (la commande se fait alors de partout) */
    public function setLocation(?float $latitude, ?float $longitude): static
    {
        if (null === $latitude || null === $longitude) {
            [$this->latitude, $this->longitude] = [null, null];
        } else {
            [$this->latitude, $this->longitude] = [round($latitude, 6), round($longitude, 6)];
        }

        return $this;
    }

    public const CLOCK_CHECKS = ['none', 'code', 'position', 'any'];

    public function getClockCheck(): string
    {
        return $this->clockCheck;
    }

    public function setClockCheck(string $check): static
    {
        if (!\in_array($check, self::CLOCK_CHECKS, true)) {
            throw new \InvalidArgumentException('Contrôle du pointage inconnu.');
        }
        $this->clockCheck = $check;
        $this->clockSecret ??= bin2hex(random_bytes(32));

        return $this;
    }

    /** Secret du code de pointage, créé à la première demande */
    public function clockSecret(): string
    {
        return $this->clockSecret ??= bin2hex(random_bytes(32));
    }

    /** @return array{active: bool, mode: string, goal: int, maxPrice: ?int} goal : un nombre de visites, ou des millimes */
    public function getLoyaltyProgram(): array
    {
        return $this->loyaltyProgram + ['active' => false, 'mode' => 'visits', 'goal' => 10, 'maxPrice' => null];
    }

    public function setLoyaltyProgram(bool $active, string $mode, int $goal, ?int $maxPrice): void
    {
        $this->loyaltyProgram = ['active' => $active, 'mode' => $mode, 'goal' => $goal, 'maxPrice' => $maxPrice];
    }

    public const SUMMARY_ITEMS = ['sales', 'outflows', 'balance', 'cash', 'leak', 'partners', 'attention'];

    /**
     * Réglages du résumé du soir, complétés par les valeurs par défaut.
     *
     * @return array{enabled: bool, time: string, phones: list<string>, language: string, items: array<string, bool>, onlyAlerts: bool, email: bool}
     */
    public function getEveningSummarySettings(): array
    {
        $s = $this->eveningSummary;
        $items = [];
        foreach (self::SUMMARY_ITEMS as $item) {
            $items[$item] = (bool) ($s['items'][$item] ?? true);
        }
        $time = \is_string($s['time'] ?? null) && 1 === preg_match('/^([01]\d|2[0-3]):[0-5]\d$/', $s['time']) ? $s['time'] : '23:30';

        return [
            'enabled' => (bool) ($s['enabled'] ?? false),
            'time' => $time,
            'phones' => array_values(array_filter(array_map('strval', (array) ($s['phones'] ?? [])))),
            'language' => \in_array($s['language'] ?? null, ['derja', 'fr', 'ar'], true) ? $s['language'] : 'derja',
            'items' => $items,
            'onlyAlerts' => (bool) ($s['onlyAlerts'] ?? false),
            'email' => (bool) ($s['email'] ?? true),
        ];
    }

    /** @param array<string, mixed> $settings */
    public function setEveningSummarySettings(array $settings): static
    {
        $this->eveningSummary = $settings;

        return $this;
    }

    public function getAddress(): ?string { return $this->address; }
    public function getEmployerCnss(): ?string { return $this->employerCnss; }
    public function getWorkAccidentRate(): ?float { return $this->workAccidentRate; }

    /** @return list<array{since: string, label: string, rates: array<string, mixed>, savedAt: string, savedBy: string|null}> du plus ancien au plus récent */
    public function getPayrollRates(): array
    {
        return array_map(static function (array $entry): array {
            // La dernière tranche de l'impôt n'a pas de plafond : écrite null dans la base
            foreach ($entry['rates']['brackets'] ?? [] as $i => [$ceiling, $rate]) {
                $entry['rates']['brackets'][$i] = [$ceiling ?? \PHP_INT_MAX, (float) $rate];
            }

            return $entry;
        }, $this->payrollRates ?? []);
    }

    /** @param list<array{since: string, label: string, rates: array<string, mixed>, savedAt: string, savedBy: string|null}> $entries */
    public function setPayrollRates(array $entries): void
    {
        usort($entries, static fn (array $a, array $b) => $a['since'] <=> $b['since']);
        foreach ($entries as &$entry) {
            foreach ($entry['rates']['brackets'] ?? [] as $i => [$ceiling, $rate]) {
                $entry['rates']['brackets'][$i] = [\PHP_INT_MAX === $ceiling ? null : $ceiling, $rate];
            }
        }
        unset($entry);
        $this->payrollRates = [] === $entries ? null : $entries;
    }

    /** @return list<array{code: string, label: string, minGross: int, transportAllowance: int, attendanceBonus: int}> */
    public function getSalaryGrid(): array { return $this->salaryGrid ?? []; }

    /** @param list<array{code: string, label: string, minGross: int, transportAllowance: int, attendanceBonus: int}> $grid */
    public function setSalaryGrid(array $grid): void { $this->salaryGrid = [] === $grid ? null : array_values($grid); }

    /** @return array{code: string, label: string, minGross: int, transportAllowance: int, attendanceBonus: int}|null */
    public function gridCategory(?string $code): ?array
    {
        foreach ($this->getSalaryGrid() as $row) {
            if (null !== $code && mb_strtolower(trim($code)) === mb_strtolower($row['code'])) {
                return $row;
            }
        }

        return null;
    }

    public function setEmployerDetails(?string $address, ?string $employerCnss, ?float $workAccidentRate): void
    {
        $clean = static fn (?string $v) => null === $v || '' === trim($v) ? null : trim($v);
        $this->address = $clean($address);
        $this->employerCnss = $clean($employerCnss);
        $this->workAccidentRate = null === $workAccidentRate ? null : max(0.0, min(0.1, $workAccidentRate));
    }
}
