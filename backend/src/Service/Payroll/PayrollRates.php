<?php

namespace App\Service\Payroll;

use App\Entity\Cafe;
use App\Entity\ClosedPayslip;
use App\Exception\BusinessRuleException;
use App\Service\Money;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Taux de paie saisis par le propriétaire, chacun à partir du mois de son choix.
 *
 * Seuls les taux qui changent sont enregistrés : les autres continuent de suivre le barème intégré à Mhasbi.
 * Un mois dont la paie est clôturée ne change plus : on ne peut ni saisir, ni modifier, ni retirer un taux qui le toucherait.
 */
final class PayrollRates
{
    /** Taux et montants modifiables : [libellé, unité, minimum, maximum]. % : en pour cent ; DT : en dinars. */
    public const FIELDS = [
        // Le plafond de la part salariale garde le calcul « du net au brut » possible (voir TunisianPayroll::grossForNet())
        'cnssEmployee' => ['CNSS, part salariale', '%', 0, 15],
        'cnssEmployer' => ['CNSS, part patronale', '%', 0, 40],
        'tfp' => ['TFP, formation professionnelle', '%', 0, 10],
        'foprolos' => ['FOPROLOS, logement social', '%', 0, 10],
        'cssRate' => ['CSS, contribution sociale de solidarité', '%', 0, 10],
        'cssThreshold' => ['CSS, revenu annuel non soumis', 'DT', 0, 1_000_000],
        'professionalRate' => ['Frais professionnels', '%', 0, 100],
        'professionalCap' => ['Frais professionnels, plafond par an', 'DT', 0, 1_000_000],
        'headOfFamily' => ['Déduction chef de famille, par an', 'DT', 0, 100_000],
        'perChild' => ['Déduction par enfant, par an', 'DT', 0, 100_000],
        'smig48' => ['SMIG mensuel, régime 48 h', 'DT', 100, 10_000],
        'smig40' => ['SMIG mensuel, régime 40 h', 'DT', 100, 10_000],
    ];
    private const MAX_BRACKET_RATE = 50;
    private const MAX_BRACKETS = 12;
    /** Montant brut de l'exemple montré avant d'enregistrer (millimes) */
    private const EXAMPLE = 1_000_000;

    public function __construct(private readonly EntityManagerInterface $em)
    {
    }

    /** Dernier mois clôturé (AAAA-MM) : les taux ne changent plus jusque-là. */
    public function lastClosedMonth(Cafe $cafe): ?string
    {
        return $this->em->createQuery('SELECT MAX(c.month) FROM '.ClosedPayslip::class.' c WHERE c.cafe = :cafe')->setParameter('cafe', $cafe)->getSingleScalarResult();
    }

    /**
     * Prépare une saisie sans l'enregistrer : la nouvelle liste de taux et ce qui change.
     *
     * @param array<string, mixed> $values   taux en % et montants en DT, tels que saisis
     * @param mixed                $brackets tranches de l'impôt : [{ to: DT ou null, rate: % }], null : inchangées
     * @param string|null          $replaces mois de la saisie modifiée, null : nouvelle saisie
     *
     * @return array{entries: list<array<string, mixed>>, changes: list<array{label: string, before: string, after: string}>, example: array{gross: int, before: int, after: int}}
     */
    public function draft(Cafe $cafe, string $since, ?string $label, array $values, mixed $brackets, ?string $replaces, ?string $by): array
    {
        $entries = $cafe->getPayrollRates();
        if (null !== $replaces && !\in_array($replaces, array_column($entries, 'since'), true)) {
            throw new BusinessRuleException(['Ces taux n\'existent plus : rouvrez la page.']);
        }
        if ($since !== $replaces && \in_array($since, array_column($entries, 'since'), true)) {
            throw new BusinessRuleException([sprintf('Des taux sont déjà saisis à partir de %s : modifiez-les.', self::label($since))]);
        }
        $first = array_key_first(TunisianPayroll::RATE_SCHEDULE);
        $latest = self::latest();
        if ($since < $first || $since > $latest) {
            throw new BusinessRuleException([sprintf('Choisissez un mois entre %s et %s.', self::label($first), self::label($latest))]);
        }
        $this->assertOpen($cafe, null === $replaces ? $since : min($since, $replaces));

        $others = array_values(array_filter($entries, static fn (array $e) => $e['since'] !== $replaces));
        $base = TunisianPayroll::ratesFor($since, $others);
        $errors = [];
        $rates = $changes = [];
        foreach (self::FIELDS as $key => [$name, $unit, $min, $max]) {
            if (!\array_key_exists($key, $values)) {
                continue;
            }
            $number = self::number($values[$key]);
            if (null === $number || $number < $min || $number > $max) {
                $errors[] = sprintf('%s : indiquez un nombre entre %s et %s %s.', $name, $min, number_format($max, 0, ',', ' '), $unit);
                continue;
            }
            $value = '%' === $unit ? round($number / 100, 5) : (int) round($number * 1000);
            if (abs($value - $base[$key]) > 1e-9) {
                $rates[$key] = $value;
                $changes[] = ['label' => $name, 'before' => self::display($key, $base[$key]), 'after' => self::display($key, $value)];
            }
        }
        if (null !== $brackets) {
            [$rows, $problem] = self::brackets($brackets);
            if (null !== $problem) {
                $errors[] = $problem;
            } elseif ($rows != $base['brackets']) {
                $rates['brackets'] = $rows;
                $changes[] = ['label' => 'IRPP, barème annuel', 'before' => self::displayBrackets($base['brackets']), 'after' => self::displayBrackets($rows)];
            }
        }
        if ([] !== $errors) {
            throw new BusinessRuleException($errors);
        }
        if ([] === $rates) {
            throw new BusinessRuleException([sprintf('Aucun taux ne change à partir de %s.', self::label($since))]);
        }
        $label = trim((string) $label);
        $others[] = ['since' => $since, 'label' => '' === $label ? 'Taux saisis' : mb_substr($label, 0, 80), 'rates' => $rates,
            'savedAt' => (new \DateTimeImmutable())->format(\DATE_ATOM), 'savedBy' => $by];
        usort($others, static fn (array $a, array $b) => $a['since'] <=> $b['since']);

        return ['entries' => $others, 'changes' => $changes,
            'example' => ['gross' => self::EXAMPLE, 'before' => self::net($since, $entries), 'after' => self::net($since, $others)]];
    }

    public function remove(Cafe $cafe, string $since): void
    {
        $entries = $cafe->getPayrollRates();
        $left = array_values(array_filter($entries, static fn (array $e) => $e['since'] !== $since));
        if (\count($left) === \count($entries)) {
            throw new BusinessRuleException(['Ces taux n\'existent plus : rouvrez la page.']);
        }
        $this->assertOpen($cafe, $since);
        $cafe->setPayrollRates($left);
    }

    /**
     * Barème d'un mois, pour l'écran : valeurs affichées, valeurs à modifier, historique des saisies et des lois intégrées.
     *
     * @return array<string, mixed>
     */
    public function view(Cafe $cafe, string $month): array
    {
        $entries = $cafe->getPayrollRates();
        $r = TunisianPayroll::ratesFor($month, $entries);
        $closed = $this->lastClosedMonth($cafe);
        $custom = static fn (string $key): ?string => $r['custom'][$key] ?? null;
        $rows = [];
        foreach (self::FIELDS as $key => [$name, $unit]) {
            $value = '%' === $unit ? round($r[$key] * 100, 3) : $r[$key] / 1000;
            $rows[] = ['key' => $key, 'label' => $name, 'value' => $value, 'unit' => $unit, 'customSince' => $custom($key)];
        }

        return [
            'month' => $month, 'monthLabel' => self::label($month), 'since' => $r['since'], 'sinceLabel' => self::label($r['since']), 'label' => $r['label'],
            'rates' => $rows,
            // Le taux « accident du travail » dépend de l'activité de l'établissement : il se règle dans les informations employeur
            'workAccident' => round(($cafe->getWorkAccidentRate() ?? $r['workAccident']) * 100, 3), 'workAccidentCustom' => null !== $cafe->getWorkAccidentRate(),
            'brackets' => array_map(static fn (array $b, int $i) => ['from' => 0 === $i ? 0 : $r['brackets'][$i - 1][0], 'to' => \PHP_INT_MAX === $b[0] ? null : $b[0], 'rate' => round($b[1] * 100, 3)],
                $r['brackets'], array_keys($r['brackets'])),
            'bracketsCustomSince' => $custom('brackets'),
            'firstMonth' => array_key_first(TunisianPayroll::RATE_SCHEDULE), 'lastMonth' => self::latest(),
            'closedUntil' => $closed, 'closedUntilLabel' => null === $closed ? null : self::label($closed),
            'entries' => array_map(fn (array $e) => [
                'since' => $e['since'], 'sinceLabel' => self::label($e['since']), 'label' => $e['label'], 'by' => $e['savedBy'], 'at' => $e['savedAt'],
                'locked' => null !== $closed && $e['since'] <= $closed,
                'changes' => array_map(static fn (string $key) => 'brackets' === $key
                    ? ['key' => $key, 'label' => 'IRPP, barème annuel', 'value' => self::displayBrackets($e['rates'][$key])]
                    : ['key' => $key, 'label' => self::FIELDS[$key][0], 'value' => self::display($key, $e['rates'][$key])], array_keys($e['rates'])),
            ], array_reverse($entries)),
            'history' => array_map(static fn (string $since) => ['since' => $since, 'sinceLabel' => self::label($since), 'label' => TunisianPayroll::RATE_SCHEDULE[$since]['label']],
                array_reverse(array_keys(TunisianPayroll::RATE_SCHEDULE))),
        ];
    }

    /** On prépare une réforme au plus deux ans à l'avance : au-delà, c'est une faute de frappe. */
    private static function latest(): string
    {
        return (new \DateTimeImmutable('first day of this month'))->modify('+24 months')->format('Y-m');
    }

    private function assertOpen(Cafe $cafe, string $since): void
    {
        $closed = $this->lastClosedMonth($cafe);
        if (null !== $closed && $since <= $closed) {
            throw new BusinessRuleException([sprintf('La paie de %s est clôturée : ses taux ne changent plus. Choisissez un mois après %s.', self::label($closed), self::label($closed))]);
        }
    }

    /** @param list<array{since: string, label: string, rates: array<string, mixed>}> $entries */
    private static function net(string $month, array $entries): int
    {
        TunisianPayroll::forMonth($month, $entries);
        $net = (int) TunisianPayroll::fromGross(self::EXAMPLE)['net'];
        TunisianPayroll::forMonth(null);

        return $net;
    }

    /** @return array{0: list<array{0: int, 1: float}>, 1: string|null} tranches lues, ou ce qui ne va pas */
    private static function brackets(mixed $input): array
    {
        if (!\is_array($input) || [] === $input || \count($input) > self::MAX_BRACKETS) {
            return [[], sprintf('IRPP : le barème compte entre 1 et %d tranches.', self::MAX_BRACKETS)];
        }
        $rows = [];
        $input = array_values($input);
        foreach ($input as $i => $row) {
            $last = $i === \count($input) - 1;
            $to = \is_array($row) ? self::number($row['to'] ?? null) : null;
            $rate = \is_array($row) ? self::number($row['rate'] ?? null) : null;
            if (null === $rate || $rate < 0 || $rate > self::MAX_BRACKET_RATE) {
                return [[], sprintf('IRPP, tranche %d : indiquez un taux entre 0 et %d %%.', $i + 1, self::MAX_BRACKET_RATE)];
            }
            if ($last) {
                $to = \PHP_INT_MAX;
            } elseif (null === $to || $to <= 0 || $to > 10_000_000 || floor($to) !== $to) {
                return [[], sprintf('IRPP, tranche %d : indiquez son plafond en dinars, sans millimes.', $i + 1)];
            }
            if ([] !== $rows && $to <= $rows[$i - 1][0]) {
                return [[], sprintf('IRPP, tranche %d : son plafond doit dépasser celui de la tranche précédente.', $i + 1)];
            }
            if ([] !== $rows && $rate / 100 < $rows[$i - 1][1]) {
                return [[], sprintf('IRPP, tranche %d : son taux ne peut pas être plus bas que celui de la tranche précédente.', $i + 1)];
            }
            $rows[] = [(int) $to, round($rate / 100, 5)];
        }

        return [$rows, null];
    }

    /** Nombre saisi (« 9,68 », « 1 200,5 ») ; null si ce n'en est pas un. */
    private static function number(mixed $v): ?float
    {
        if (!\is_string($v) && !\is_int($v) && !\is_float($v)) {
            return null;
        }
        $v = str_replace([' ', "\u{00A0}", "\u{202F}", ','], ['', '', '', '.'], trim((string) $v));

        return is_numeric($v) && is_finite((float) $v) ? (float) $v : null;
    }

    private static function display(string $key, int|float $value): string
    {
        return '%' === self::FIELDS[$key][1] ? self::percent((float) $value) : Money::format((int) $value).' DT';
    }

    public static function percent(float $rate): string
    {
        return rtrim(rtrim(number_format($rate * 100, 3, ',', ''), '0'), ',').' %';
    }

    /** @param list<array{0: int, 1: float}> $rows */
    private static function displayBrackets(array $rows): string
    {
        return implode(' ; ', array_map(static fn (array $b) => \PHP_INT_MAX === $b[0]
            ? 'au-delà : '.self::percent($b[1]) : sprintf('jusqu\'à %s DT : %s', number_format($b[0], 0, ',', ' '), self::percent($b[1])), $rows));
    }

    private static function label(string $month): string
    {
        return \App\Controller\Api\PayrollController::label($month);
    }
}
