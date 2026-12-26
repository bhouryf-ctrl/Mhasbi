<?php

namespace App\Service\Payroll;

/**
 * Bulletin de paie d'un salarié en Tunisie (calcul pur, montants en millimes).
 *
 * - CNSS salarié 9,18 % du brut (régime général) ; part patronale 16,57 %.
 * - IRPP : barème annuel de la loi de finances 2025, sur le salaire imposable annualisé
 *   (brut − CNSS) × 12, moins les frais professionnels (10 %, plafonnés à 2 000 DT par an),
 *   moins les déductions pour charges de famille (chef de famille 300 DT, 100 DT par enfant, 4 enfants au plus).
 * - Contribution sociale de solidarité (CSS) : 0,5 % du revenu net imposable au-delà de 5 000 DT par an, 1 % à partir de janvier 2027.
 * - Journées non payées (arrêt maladie, congé sans solde, absence non justifiée) : brut du mois / 26 par jour.
 * - Mois de départ : seuls les jours travaillés jusqu'au dernier jour sont payés (brut / 26 par jour), plus les
 *   indemnités de sortie (congés non pris, préavis : soumis aux cotisations ; licenciement : à part, voir withSeverance()).
 *
 * Ces règles sont celles en vigueur au moment de l'écriture : le comptable reste la référence.
 */
final class TunisianPayroll
{
    public const CNSS_EMPLOYEE = 0.0918;
    public const CNSS_EMPLOYER = 0.1657;
    public const WORK_ACCIDENT = 0.005;
    public const TFP = 0.02;
    public const FOPROLOS = 0.01;
    public const WORKING_DAYS = 26;
    /** SMIG mensuel brut, régime 48 h (non agricole), par année d'entrée en vigueur (1er janvier). Indicatif. */
    public const SMIG_48 = [2025 => 528_320, 2026 => 554_736, 2027 => 582_400];
    /**
     * SMIG mensuel brut, régime 40 h : son taux horaire est un peu plus élevé que celui du régime 48 h
     * (rapport 390,692 / 459,264 des montants officiels de 2023, appliqué aux années suivantes). Indicatif, à vérifier.
     */
    public const SMIG_40 = [2025 => 449_447, 2026 => 471_920, 2027 => 495_453];

    /** Régimes de paie selon le contrat */
    public const REGIME_GENERAL = 'general';
    /** Stage SIVP : indemnité de stage sans cotisations ni impôt, couverture sociale prise en charge par l'État (à faire valider) */
    public const REGIME_SIVP = 'sivp';
    /** Contrat Karama : part patronale CNSS prise en charge par l'État (à faire valider) */
    public const REGIME_KARAMA = 'karama';

    /** Barème annuel de l'IRPP (LF 2025) : [plafond de la tranche en DT, taux]. */
    public const BRACKETS = [[5000, 0.0], [10000, 0.15], [20000, 0.25], [30000, 0.30], [40000, 0.33], [50000, 0.36], [70000, 0.38], [\PHP_INT_MAX, 0.40]];
    public const PROFESSIONAL_RATE = 0.10;
    public const PROFESSIONAL_CAP = 2_000_000;
    public const HEAD_OF_FAMILY = 300_000;
    public const PER_CHILD = 100_000;
    public const MAX_CHILDREN = 4;
    public const CSS_RATE = 0.005;
    public const CSS_RATE_2027 = 0.01;
    public const CSS_THRESHOLD = 5_000_000;

    /**
     * Barème daté : chaque jeu de taux s'applique à partir du mois indiqué, jusqu'au suivant.
     * Un bulletin se calcule avec les taux de SON mois, même après une réforme (loi de finances, nouveau taux CNSS).
     * Pour une réforme : ajouter une ligne datée, sans toucher aux précédentes.
     */
    public const RATE_SCHEDULE = [
        '2025-01' => [
            'label' => 'Loi de finances 2025',
            'cnssEmployee' => self::CNSS_EMPLOYEE, 'cnssEmployer' => self::CNSS_EMPLOYER, 'workAccident' => self::WORK_ACCIDENT,
            'tfp' => self::TFP, 'foprolos' => self::FOPROLOS, 'brackets' => self::BRACKETS,
            'professionalRate' => self::PROFESSIONAL_RATE, 'professionalCap' => self::PROFESSIONAL_CAP,
            'headOfFamily' => self::HEAD_OF_FAMILY, 'perChild' => self::PER_CHILD, 'maxChildren' => self::MAX_CHILDREN,
            'cssRate' => self::CSS_RATE, 'cssThreshold' => self::CSS_THRESHOLD,
        ],
        // La CSS réduite à 0,5 % s'arrête au 31/12/2026 (article 87 de la loi de finances 2026) : retour à 1 %, le reste ne change pas
        '2027-01' => [
            'label' => 'Loi de finances 2027',
            'cnssEmployee' => self::CNSS_EMPLOYEE, 'cnssEmployer' => self::CNSS_EMPLOYER, 'workAccident' => self::WORK_ACCIDENT,
            'tfp' => self::TFP, 'foprolos' => self::FOPROLOS, 'brackets' => self::BRACKETS,
            'professionalRate' => self::PROFESSIONAL_RATE, 'professionalCap' => self::PROFESSIONAL_CAP,
            'headOfFamily' => self::HEAD_OF_FAMILY, 'perChild' => self::PER_CHILD, 'maxChildren' => self::MAX_CHILDREN,
            'cssRate' => self::CSS_RATE_2027, 'cssThreshold' => self::CSS_THRESHOLD,
        ],
    ];

    /** Mois du bulletin en cours de calcul (AAAA-MM) ; null : celui du mois en cours */
    private static ?string $month = null;

    /** @var list<array{since: string, label: string, rates: array<string, mixed>}> taux saisis par l'établissement en cours de calcul */
    private static array $custom = [];

    /** @var array<string, array<string, mixed>> barème déjà cherché, par mois */
    private static array $found = [];

    /**
     * Choisit le barème du mois avant de calculer ses bulletins.
     *
     * @param list<array{since: string, label: string, rates: array<string, mixed>}> $custom taux saisis par l'établissement (Cafe::getPayrollRates())
     */
    public static function forMonth(?string $month, array $custom = []): void
    {
        self::$month = $month;
        self::$custom = $custom;
        self::$found = [];
    }

    /**
     * Barème en vigueur pour un mois : { since, label, custom, ...taux }. Avant le premier barème connu, on prend le premier
     * (Mhasbi ne connaît pas les taux plus anciens).
     *
     * Chaque taux saisi par l'établissement s'applique à partir de son mois, et jusqu'au prochain changement de CE taux :
     * une réforme intégrée plus tard dans Mhasbi sur un autre taux ne l'efface pas.
     *
     * @param list<array{since: string, label: string, rates: array<string, mixed>}> $custom
     *
     * @return array<string, mixed>
     */
    public static function ratesFor(?string $month, array $custom = []): array
    {
        $rates = [];
        $from = [];
        $since = $label = '';
        foreach (self::RATE_SCHEDULE as $start => $set) {
            if ([] !== $rates && null !== $month && $start > $month) {
                break;
            }
            [$since, $label] = [$start, $set['label']];
            unset($set['label']);
            foreach ($set as $key => $value) {
                if (!\array_key_exists($key, $rates) || $rates[$key] !== $value) {
                    [$rates[$key], $from[$key]] = [$value, $start];
                }
            }
        }
        foreach (self::SMIG_48 as $year => $value) {
            if (!isset($rates['smig48']) || null === $month || $year <= (int) substr($month, 0, 4)) {
                [$rates['smig48'], $rates['smig40']] = [$value, self::SMIG_40[$year]];
                $from['smig48'] = $from['smig40'] = $year.'-01';
            }
        }
        $applied = [];
        foreach ($custom as $entry) {
            if (null !== $month && $entry['since'] > $month) {
                continue;
            }
            foreach ($entry['rates'] as $key => $value) {
                if (\array_key_exists($key, $rates) && $entry['since'] >= $from[$key]) {
                    [$rates[$key], $from[$key]] = [$value, $entry['since']];
                    $applied[$key] = $entry;
                }
            }
        }
        if ([] !== $applied) {
            $last = array_reduce($applied, static fn (?array $a, array $b) => null === $a || $b['since'] > $a['since'] ? $b : $a);
            [$since, $label] = $last['since'] >= $since ? [$last['since'], $last['label']] : [$since, $label.' et taux saisis'];
        }

        return ['since' => $since, 'label' => $label, 'custom' => array_map(static fn (array $e) => $e['since'], $applied)] + $rates;
    }

    /** @return array<string, mixed> barème du bulletin en cours de calcul */
    private static function current(): array
    {
        $month = self::$month ?? date('Y-m');

        return self::$found[$month] ??= self::ratesFor($month, self::$custom);
    }

    private static function rate(string $key): mixed
    {
        return self::current()[$key];
    }

    /**
     * Bulletin à partir du brut du mois (avant retenue des journées non payées).
     *
     * @return array<string, int|float>
     */
    public static function fromGross(int $monthlyGross, int $unpaidDays = 0, bool $headOfFamily = false, int $children = 0, ?float $workAccidentRate = null, int $outsideDays = 0, string $regime = self::REGIME_GENERAL): array
    {
        $sivp = self::REGIME_SIVP === $regime;
        $atRate = $sivp ? 0.0 : ($workAccidentRate ?? self::rate('workAccident'));
        $unpaidDays = max(0, min(self::WORKING_DAYS, $unpaidDays));
        // Jours après le départ du salarié : non payés, comptés à part
        $outsideDays = max(0, min(self::WORKING_DAYS - $unpaidDays, $outsideDays));
        $deduction = (int) round($monthlyGross * $unpaidDays / self::WORKING_DAYS);
        $outsideDeduction = (int) round($monthlyGross * $outsideDays / self::WORKING_DAYS);
        $gross = $monthlyGross - $deduction - $outsideDeduction;
        $cnss = $sivp ? 0 : (int) round($gross * self::rate('cnssEmployee'));
        $taxable = $gross - $cnss;

        $annual = $taxable * 12;
        $professional = (int) min(round($annual * self::rate('professionalRate')), self::rate('professionalCap'));
        $family = ($headOfFamily ? self::rate('headOfFamily') : 0) + min(max(0, $children), self::rate('maxChildren')) * self::rate('perChild');
        $base = max(0, $annual - $professional - $family);
        $irpp = $sivp ? 0 : (int) round(self::annualTax($base) / 12);
        $css = $sivp ? 0 : (int) round(max(0, $base - self::rate('cssThreshold')) * self::rate('cssRate') / 12);
        $net = $gross - $cnss - $irpp - $css;

        $employer = [
            'cnssEmployer' => self::REGIME_GENERAL === $regime ? (int) round($gross * self::rate('cnssEmployer')) : 0,
            'workAccident' => (int) round($gross * $atRate),
            'tfp' => $sivp ? 0 : (int) round($gross * self::rate('tfp')),
            'foprolos' => $sivp ? 0 : (int) round($gross * self::rate('foprolos')),
        ];

        return [
            'baseGross' => $monthlyGross,
            'unpaidDays' => $unpaidDays,
            'dayRate' => (int) round($monthlyGross / self::WORKING_DAYS),
            'unpaidDeduction' => $deduction,
            'outsideDays' => $outsideDays,
            'outsideDeduction' => $outsideDeduction,
            'severance' => 0,
            'gross' => $gross,
            'cnss' => $cnss,
            'taxable' => $taxable,
            'annualTaxable' => $annual,
            'professionalExpenses' => $professional,
            'familyDeductions' => $family,
            'annualBase' => $base,
            'irpp' => $irpp,
            'css' => $css,
            'net' => $net,
            'workAccidentRate' => $atRate,
            'regime' => $regime,
            'ratesSince' => self::current()['since'],
            'extras' => [],
            'extrasTotal' => 0,
        ] + $employer + ['employerCost' => $gross + array_sum($employer)];
    }

    /**
     * Bulletin quand le salaire convenu est un net : on retrouve le brut qui donne ce net pour un mois complet,
     * puis on retire les journées non payées sur ce brut.
     *
     * @return array<string, int|float>
     */
    public static function fromNet(int $monthlyNet, int $unpaidDays = 0, bool $headOfFamily = false, int $children = 0, ?float $workAccidentRate = null, int $outsideDays = 0, string $regime = self::REGIME_GENERAL): array
    {
        return self::fromGross(self::grossForNet($monthlyNet, $headOfFamily, $children, $regime), $unpaidDays, $headOfFamily, $children, $workAccidentRate, $outsideDays, $regime);
    }

    /** Éléments variables qui reviennent chaque mois : annualisés pour l'impôt comme le salaire */
    private const REGULAR_EXTRAS = ['transport', 'presence'];

    /**
     * Ajoute au bulletin des gains bruts soumis à cotisations et à l'impôt (primes, indemnités, heures sup) :
     * CNSS, IRPP et CSS sont recalculés sur le nouveau brut.
     *
     * @param array<string, mixed>                                                          $slip   résultat de fromGross()
     * @param list<array{code: string, label: string, amount: int, base?: int|float|null, unit?: string|null, rate?: string|null}> $extras
     *
     * @return array<string, mixed>
     */
    public static function withExtras(array $slip, array $extras, bool $headOfFamily = false, int $children = 0, ?float $workAccidentRate = null): array
    {
        $extras = array_values(array_filter($extras, static fn (array $e) => $e['amount'] > 0));
        if ([] === $extras) {
            return $slip;
        }
        $total = array_sum(array_column($extras, 'amount'));
        $regime = $slip['regime'] ?? self::REGIME_GENERAL;
        // Éléments qui reviennent chaque mois (transport, prime de présence) : annualisés comme le salaire.
        // Éléments ponctuels (prime exceptionnelle, heures en plus, fériés travaillés, indemnités de départ) :
        // imposés au taux marginal de l'année (impôt sur salaire annuel + élément, moins impôt sur salaire annuel),
        // et non multipliés par 12 comme s'ils revenaient chaque mois. Méthode à faire valider par le comptable.
        $regularTotal = array_sum(array_map(static fn (array $e) => \in_array($e['code'], self::REGULAR_EXTRAS, true) ? $e['amount'] : 0, $extras));
        $oneOff = $total - $regularTotal;
        $regular = self::fromGross((int) $slip['gross'] + $regularTotal, 0, $headOfFamily, $children, $workAccidentRate, 0, $regime);
        $new = self::fromGross((int) $slip['gross'] + $total, 0, $headOfFamily, $children, $workAccidentRate, 0, $regime);
        if ($oneOff > 0 && self::REGIME_SIVP !== $regime) {
            $oneOffTaxable = $oneOff - ((int) $new['cnss'] - (int) $regular['cnss']);
            $annual = (int) $regular['annualTaxable'] + $oneOffTaxable;
            $professional = (int) min(round($annual * self::rate('professionalRate')), self::rate('professionalCap'));
            $base = max(0, $annual - $professional - (int) $regular['familyDeductions']);
            $irpp = (int) $regular['irpp'] + self::annualTax($base) - self::annualTax((int) $regular['annualBase']);
            $cssOf = static fn (int $b): float => max(0, $b - self::rate('cssThreshold')) * self::rate('cssRate');
            $css = (int) $regular['css'] + (int) round($cssOf($base) - $cssOf((int) $regular['annualBase']));
            $new = array_merge($new, [
                'taxable' => (int) $new['gross'] - (int) $new['cnss'],
                'annualTaxable' => $regular['annualTaxable'], 'professionalExpenses' => $regular['professionalExpenses'], 'annualBase' => $regular['annualBase'],
                'oneOffTaxable' => $oneOffTaxable,
                'irpp' => $irpp, 'css' => $css, 'net' => (int) $new['gross'] - (int) $new['cnss'] - $irpp - $css,
            ]);
        }

        return array_merge($new, [
            'baseGross' => $slip['baseGross'], 'unpaidDays' => $slip['unpaidDays'], 'dayRate' => $slip['dayRate'], 'unpaidDeduction' => $slip['unpaidDeduction'],
            'outsideDays' => $slip['outsideDays'] ?? 0, 'outsideDeduction' => $slip['outsideDeduction'] ?? 0,
            'extras' => $extras, 'extrasTotal' => $total,
        ]);
    }

    /**
     * Indemnité de licenciement ajoutée au net, hors CNSS et hors IRPP (à faire valider par le comptable).
     *
     * @param array<string, mixed> $slip
     *
     * @return array<string, mixed>
     */
    public static function withSeverance(array $slip, int $severance): array
    {
        $severance = max(0, $severance);
        $slip['severance'] = $severance;
        $slip['net'] = (int) $slip['net'] + $severance;
        $slip['employerCost'] = (int) $slip['employerCost'] + $severance;

        return $slip;
    }

    /**
     * Indemnité de licenciement proposée : un jour de salaire brut par mois de présence, au plus trois mois de salaire.
     * Proposition à faire valider : la convention collective ou le jugement peuvent prévoir davantage.
     */
    public static function suggestedSeverance(int $monthlyGross, int $seniorityMonths): int
    {
        return (int) min(round($monthlyGross / self::WORKING_DAYS * max(0, $seniorityMonths)), 3 * $monthlyGross);
    }

    /**
     * SMIG mensuel applicable au mois AAAA-MM selon l'horaire du contrat : régime 48 h, régime 40 h,
     * entre les deux au prorata, et au-dessous de 40 h au prorata du régime 40 h.
     *
     * @param list<array{since: string, label: string, rates: array<string, mixed>}> $custom taux saisis par l'établissement
     */
    public static function smig(string $month, ?int $weeklyHours = null, array $custom = []): int
    {
        $rates = self::ratesFor($month, $custom);
        [$s48, $s40] = [$rates['smig48'], $rates['smig40']];
        $hours = null === $weeklyHours || $weeklyHours <= 0 ? 48 : min(48, $weeklyHours);
        if ($hours <= 40) {
            return (int) round($s40 * $hours / 40);
        }

        return (int) round($s40 + ($s48 - $s40) * ($hours - 40) / 8);
    }

    /** Brut (au millime) dont le net d'un mois complet est le plus proche du net voulu, sans le dépasser. */
    public static function grossForNet(int $net, bool $headOfFamily = false, int $children = 0, string $regime = self::REGIME_GENERAL): int
    {
        if ($net <= 0) {
            return 0;
        }
        if (self::REGIME_SIVP === $regime) {
            return $net;
        }
        [$low, $high] = [$net, $net * 3];
        while ($low < $high) {
            $mid = intdiv($low + $high + 1, 2);
            if (self::fromGross($mid, 0, $headOfFamily, $children, null, 0, $regime)['net'] <= $net) {
                $low = $mid;
            } else {
                $high = $mid - 1;
            }
        }
        // Le net peut tomber un millime sous la cible (arrondis) : on garde le brut juste au-dessus s'il est plus proche
        $next = self::fromGross($low + 1, 0, $headOfFamily, $children, null, 0, $regime)['net'];
        $current = self::fromGross($low, 0, $headOfFamily, $children, null, 0, $regime)['net'];

        return abs($next - $net) < abs($current - $net) ? $low + 1 : $low;
    }

    /**
     * Lignes du bulletin, dans l'ordre d'un bulletin tunisien : rubrique, base, taux et montant pour le salarié,
     * taux et montant pour l'employeur. Montants signés côté salarié (gain +, retenue −).
     *
     * @param array<string, int|float> $s résultat de fromGross()
     *
     * @return list<array<string, mixed>>
     */
    public static function lines(array $s): array
    {
        $line = static fn (string $code, string $label, string $kind, ?int $base = null, ?string $baseUnit = null, ?float $employeeRate = null, ?int $employee = null, ?float $employerRate = null, ?int $employer = null, ?string $rateLabel = null) => [
            'code' => $code, 'label' => $label, 'kind' => $kind, 'base' => $base, 'baseUnit' => $baseUnit,
            'employeeRate' => $employeeRate, 'employeeRateLabel' => $rateLabel ?? (null === $employeeRate ? null : self::percent($employeeRate)), 'employee' => $employee,
            'employerRate' => $employerRate, 'employerRateLabel' => null === $employerRate ? null : self::percent($employerRate), 'employer' => $employer,
        ];
        $gross = (int) $s['gross'];
        $regime = $s['regime'] ?? self::REGIME_GENERAL;
        $lines = [$line('base', self::REGIME_SIVP === $regime ? 'Indemnité de stage (SIVP)' : 'Salaire de base', 'gain', self::WORKING_DAYS, 'days', null, (int) $s['baseGross'])];
        if ($s['unpaidDays'] > 0) {
            $lines[] = $line('unpaid', 'Retenue journées non payées (maladie, sans solde, absences)', 'gain', (int) $s['unpaidDays'], 'days', null, -(int) $s['unpaidDeduction'], null, null, self::money((int) $s['dayRate']).' / j');
        }
        if (($s['outsideDays'] ?? 0) > 0) {
            $lines[] = $line('outside', 'Jours hors contrat : avant l\'embauche ou après la sortie (non payés)', 'gain', (int) $s['outsideDays'], 'days', null, -(int) $s['outsideDeduction'], null, null, self::money((int) $s['dayRate']).' / j');
        }
        foreach ($s['extras'] ?? [] as $e) {
            $lines[] = $line($e['code'], $e['label'], 'gain', isset($e['base']) ? (int) round((float) $e['base']) : null, $e['unit'] ?? null, null, (int) $e['amount'], null, null, $e['rate'] ?? null);
        }
        $lines[] = $line('gross', 'Salaire brut', 'total', null, null, null, $gross);
        if (self::REGIME_SIVP === $regime) {
            $lines[] = $line('sivp', 'Stage SIVP : sans CNSS, sans IRPP ni CSS (couverture sociale prise en charge par l\'État)', 'total', null, null, null, null);
            $lines[] = $line('net', 'Net à payer', 'net', null, null, null, (int) $s['net']);
            $lines[] = $line('cost', 'Coût total employeur', 'cost', null, null, null, null, null, (int) $s['employerCost']);

            return $lines;
        }
        $lines[] = self::REGIME_KARAMA === $regime
            ? $line('cnss', 'CNSS – part patronale prise en charge par l\'État (contrat Karama)', 'contribution', $gross, 'dt', self::rate('cnssEmployee'), -(int) $s['cnss'], null, 0)
            : $line('cnss', 'CNSS – régime général', 'contribution', $gross, 'dt', self::rate('cnssEmployee'), -(int) $s['cnss'], self::rate('cnssEmployer'), (int) $s['cnssEmployer']);
        $lines[] = $line('at', (abs(($s['workAccidentRate'] ?? self::rate('workAccident')) - self::rate('workAccident')) < 1e-9 ? 'Accident du travail (taux moyen)' : 'Accident du travail'), 'contribution', $gross, 'dt', null, null, (float) ($s['workAccidentRate'] ?? self::rate('workAccident')), (int) $s['workAccident']);
        $lines[] = $line('tfp', 'TFP – taxe de formation professionnelle', 'contribution', $gross, 'dt', null, null, self::rate('tfp'), (int) $s['tfp']);
        $lines[] = $line('foprolos', 'FOPROLOS – logement social', 'contribution', $gross, 'dt', null, null, self::rate('foprolos'), (int) $s['foprolos']);
        $lines[] = $line('taxable', 'Salaire imposable (brut − CNSS)', 'total', null, null, null, (int) $s['taxable']);
        $lines[] = $line('irpp', 'IRPP – retenue à la source', 'tax', (int) round($s['annualBase'] / 12), 'dt', null, -(int) $s['irpp'], null, null, 'barème');
        $lines[] = $line('css', 'CSS – contribution sociale de solidarité', 'tax', (int) round(max(0, $s['annualBase'] - self::rate('cssThreshold')) / 12), 'dt', self::rate('cssRate'), -(int) $s['css']);
        $lines[] = $line('deductions', 'Total des retenues', 'total', null, null, null, -(int) ($s['cnss'] + $s['irpp'] + $s['css']), null, (int) ($s['employerCost'] - $gross - ($s['severance'] ?? 0)));
        if (($s['severance'] ?? 0) > 0) {
            $lines[] = $line('severance', 'Indemnité de licenciement (hors CNSS et IRPP)', 'gain', null, null, null, (int) $s['severance']);
        }
        $lines[] = $line('net', 'Net à payer', 'net', null, null, null, (int) $s['net']);
        $lines[] = $line('cost', 'Coût total employeur (brut + charges)', 'cost', null, null, null, null, null, (int) $s['employerCost']);

        return $lines;
    }

    /**
     * Détail de l'IRPP annuel tranche par tranche.
     *
     * @return list<array{from: int, to: int|null, rate: float, rateLabel: string, base: int, tax: int}>
     */
    public static function brackets(int $annualBase): array
    {
        $rows = [];
        $floor = 0;
        foreach (self::rate('brackets') as [$ceiling, $rate]) {
            $top = \PHP_INT_MAX === $ceiling ? null : $ceiling * 1000;
            $inside = max(0, min($annualBase, $top ?? $annualBase) - $floor);
            $rows[] = ['from' => $floor, 'to' => $top, 'rate' => $rate, 'rateLabel' => self::percent($rate), 'base' => $inside, 'tax' => (int) round($inside * $rate)];
            if (null === $top || $annualBase <= $top) {
                break;
            }
            $floor = $top;
        }

        return $rows;
    }

    /**
     * Paie « à l'envers » : du net convenu au brut, puis vérification.
     *
     * @return array<string, int>
     */
    public static function reverse(int $contractNet, bool $headOfFamily = false, int $children = 0, string $regime = self::REGIME_GENERAL): array
    {
        $gross = self::grossForNet($contractNet, $headOfFamily, $children, $regime);
        $full = self::fromGross($gross, 0, $headOfFamily, $children, null, 0, $regime);

        return [
            'contractNet' => $contractNet,
            'gross' => $gross,
            'cnss' => (int) $full['cnss'],
            'irpp' => (int) $full['irpp'],
            'css' => (int) $full['css'],
            'net' => (int) $full['net'],
            'rounding' => (int) $full['net'] - $contractNet,
        ];
    }

    private static function percent(float $rate): string
    {
        return rtrim(rtrim(number_format($rate * 100, 2, ',', ''), '0'), ',').' %';
    }

    private static function money(int $millimes): string
    {
        return number_format($millimes / 1000, 3, ',', ' ');
    }

    /** IRPP annuel (millimes) sur une base annuelle (millimes). */
    public static function annualTax(int $base): int
    {
        $tax = 0.0;
        $floor = 0;
        foreach (self::rate('brackets') as [$ceiling, $rate]) {
            $ceiling = \PHP_INT_MAX === $ceiling ? \PHP_INT_MAX : $ceiling * 1000;
            if ($base <= $floor) {
                break;
            }
            $tax += (min($base, $ceiling) - $floor) * $rate;
            $floor = $ceiling;
        }

        return (int) round($tax);
    }

    /**
     * Jours ouvrables d'une période comptés dans un mois : les jours de repos du salarié ne comptent pas
     * (le dimanche s'il n'en a pas), ni les jours fériés (sauf $skipHolidays = false).
     *
     * @param list<int> $restDays jours ISO 1 (lundi) à 7 (dimanche)
     */
    public static function workingDays(\DateTimeImmutable $from, \DateTimeImmutable $to, string $month, array $restDays = [], bool $skipHolidays = true): int
    {
        $start = new \DateTimeImmutable($month.'-01');
        $end = $start->modify('last day of this month');
        $from = max($from, $start);
        $to = min($to, $end);
        $rest = [] === $restDays ? [7] : $restDays;
        // Jours fériés : payés, ils ne comptent ni comme jours de congé ni comme jours non payés
        $holidays = $skipHolidays && $from <= $to ? TunisianHolidays::between($from, $to) : [];
        $days = 0;
        for ($d = $from; $d <= $to; $d = $d->modify('+1 day')) {
            if (!\in_array((int) $d->format('N'), $rest, true) && !isset($holidays[$d->format('Y-m-d')])) {
                ++$days;
            }
        }

        return $days;
    }
}
