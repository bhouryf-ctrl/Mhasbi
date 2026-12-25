<?php

namespace App\Service\Treasury;

use App\Entity\BankLine;
use App\Entity\Cafe;
use App\Entity\Expense;
use App\Entity\ExpenseCategory;
use App\Enum\PaymentMethod;
use App\Exception\BusinessRuleException;
use App\Service\Accounting\DeclaredMonths;
use App\Service\Analytics\SalesHistoryImport;
use App\Service\Money;
use App\Service\Text;
use Doctrine\DBAL\LockMode;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Relevé de la banque : lecture du fichier, puis pointage de chaque ligne avec les mouvements de Mhasbi.
 *
 * Les ventes par carte arrivent groupées, quelques jours plus tard et sans la commission : une ligne peut donc
 * couvrir plusieurs jours, et la différence est notée en frais bancaires.
 */
final class BankStatement
{
    private const MAX_ROWS = 5_000;
    /** Jours d'écart acceptés entre la date de Mhasbi et celle de la banque (chèque encaissé tard, virement) */
    private const DAYS_BEFORE = 20;
    private const DAYS_AFTER = 5;
    /** Jours de ventes par carte réunis au plus dans un versement, et délai du versement */
    private const CARD_DAYS = 7;
    private const CARD_DELAY = 10;
    /** Commission acceptée au plus sur un versement de cartes : au-delà, il manque sans doute autre chose */
    public const MAX_FEE_SHARE = 0.05;
    private const FEES = 'Frais bancaires';

    public function __construct(
        private readonly EntityManagerInterface $em,
        private readonly TreasuryService $treasury,
        private readonly DeclaredMonths $declared,
    ) {
    }

    /** @return array{added: int, known: int, skipped: int} */
    public function import(Cafe $cafe, string $path, string $filename): array
    {
        $rows = str_ends_with(strtolower($filename), '.csv') ? self::csv($path) : SalesHistoryImport::readXlsx($path);
        $parsed = self::parse($rows);

        return $this->em->wrapInTransaction(function () use ($cafe, $parsed): array {
            $this->em->lock($cafe, LockMode::PESSIMISTIC_WRITE);
            $added = $known = 0;
            $seen = [];
            foreach ($parsed['lines'] as $l) {
                // Deux opérations identiques le même jour sont bien deux opérations : on compte leur rang
                $base = $l['date']->format('Y-m-d').'|'.Text::key($l['label']).'|'.$l['amount'];
                $seen[$base] = ($seen[$base] ?? 0) + 1;
                $added += (int) $this->add($cafe, $l['date'], $l['label'], $l['amount'], $l['balance'], $base.'|'.$seen[$base], $known);
            }
            $this->em->flush();

            return ['added' => $added, 'known' => $known, 'skipped' => $parsed['skipped']];
        });
    }

    /** Ligne saisie à la main, pour un relevé sur papier */
    public function write(Cafe $cafe, \DateTimeImmutable $date, string $label, int $amount): BankLine
    {
        if (0 === $amount) {
            throw new BusinessRuleException(['Indiquez le montant de la ligne.']);
        }
        if ($date > new \DateTimeImmutable('today')) {
            throw new BusinessRuleException(['La date de la ligne est dans le futur.']);
        }
        $line = new BankLine($cafe, $date, $label, $amount, null, sha1(uniqid('', true)));
        $this->em->persist($line);
        $this->em->flush();

        return $line;
    }

    private function add(Cafe $cafe, \DateTimeImmutable $date, string $label, int $amount, ?int $balance, string $base, int &$known): bool
    {
        $fingerprint = sha1($base);
        if (null !== $this->em->getRepository(BankLine::class)->findOneBy(['cafe' => $cafe, 'fingerprint' => $fingerprint])) {
            ++$known;

            return false;
        }
        $this->em->persist(new BankLine($cafe, $date, $label, $amount, $balance, $fingerprint));

        return true;
    }

    /** Les banques envoient souvent du CSV en Windows-1252 */
    private static function csv(string $path): array
    {
        $content = (string) file_get_contents($path);
        if (!mb_check_encoding($content, 'UTF-8')) {
            $converted = tempnam(sys_get_temp_dir(), 'releve');
            file_put_contents($converted, mb_convert_encoding($content, 'UTF-8', 'Windows-1252'));
            try {
                return self::splitCsv($converted);
            } finally {
                @unlink($converted);
            }
        }

        return self::splitCsv($path);
    }

    /** Le séparateur se lit sur la ligne la plus fournie : les relevés commencent souvent par un en-tête libre */
    private static function splitCsv(string $path): array
    {
        $content = preg_replace('/^\xEF\xBB\xBF/', '', (string) file_get_contents($path)) ?? '';
        $lines = array_values(array_filter(preg_split('/\r\n|\n|\r/', $content) ?: [], static fn ($l) => '' !== trim($l)));
        $sep = ';';
        $best = 0;
        foreach ([';', "\t", ','] as $s) {
            $n = array_sum(array_map(static fn ($l) => substr_count($l, $s) >= 2 ? 1 : 0, \array_slice($lines, 0, 50)));
            if ($n > $best) {
                [$best, $sep] = [$n, $s];
            }
        }

        return array_map(static fn ($l) => str_getcsv($l, $sep, '"', ''), $lines);
    }

    /**
     * @param list<list<string>> $rows
     *
     * @return array{lines: list<array{date: \DateTimeImmutable, label: string, amount: int, balance: ?int}>, skipped: int}
     */
    public static function parse(array $rows): array
    {
        if (\count($rows) > self::MAX_ROWS) {
            throw new BusinessRuleException([sprintf('Le relevé dépasse %d lignes : envoyez-le en plusieurs fois.', self::MAX_ROWS)]);
        }
        $cols = null;
        foreach ($rows as $n => $row) {
            $cols = self::columns($row);
            if (null !== $cols) {
                $rows = \array_slice($rows, $n + 1);
                break;
            }
        }
        if (null === $cols) {
            throw new BusinessRuleException(['Colonnes introuvables : le relevé doit avoir une ligne de titres avec Date, Libellé, puis Débit et Crédit (ou Montant).']);
        }
        $lines = [];
        $skipped = 0;
        $cell = static fn (array $row, ?int $i): string => null === $i ? '' : trim((string) ($row[$i] ?? ''));
        foreach ($rows as $row) {
            $date = self::date($cell($row, $cols['date']));
            $debit = self::amount($cell($row, $cols['debit']));
            $credit = self::amount($cell($row, $cols['credit']));
            $amount = null !== $cols['amount'] ? self::amount($cell($row, $cols['amount'])) : (null === $debit && null === $credit ? null : abs($credit ?? 0) - abs($debit ?? 0));
            if (null === $date || null === $amount || 0 === $amount) {
                ++$skipped; // totaux, soldes de début et de fin, lignes vides
                continue;
            }
            $lines[] = ['date' => $date, 'label' => $cell($row, $cols['label']) ?: 'Opération', 'amount' => $amount, 'balance' => self::amount($cell($row, $cols['balance']))];
        }
        if ([] === $lines) {
            throw new BusinessRuleException(['Aucune opération lue dans ce fichier : vérifiez les colonnes Date et Débit, Crédit ou Montant.']);
        }

        return ['lines' => $lines, 'skipped' => $skipped];
    }

    /** @return array{date: int, label: ?int, debit: ?int, credit: ?int, amount: ?int, balance: ?int}|null */
    private static function columns(array $row): ?array
    {
        $header = array_map(static fn ($h) => Text::key((string) $h), $row);
        $find = static function (array $names) use ($header): ?int {
            foreach ($names as $n) {
                foreach ($header as $i => $h) {
                    if (preg_match('/\b'.$n.'/', $h)) {
                        return $i;
                    }
                }
            }

            return null;
        };
        $date = $find(['date op', 'date comptable', 'date(?! valeur| de valeur)', 'date']);
        [$debit, $credit, $amount] = [$find(['debit']), $find(['credit']), $find(['montant', 'amount'])];
        if (null === $date || (null === $amount && (null === $debit || null === $credit))) {
            return null;
        }

        return ['date' => $date, 'label' => $find(['libelle', 'description', 'operation', 'nature', 'motif', 'label']), 'debit' => $debit, 'credit' => $credit,
            'amount' => null !== $debit && null !== $credit ? null : $amount, 'balance' => $find(['solde', 'balance'])];
    }

    private static function date(string $v): ?\DateTimeImmutable
    {
        // Excel compte les jours depuis le 30/12/1899
        if (preg_match('/^\d{5}(\.\d+)?$/', $v)) {
            return (new \DateTimeImmutable('1899-12-30'))->modify(sprintf('+%d days', (int) $v));
        }
        foreach (['!d/m/Y' => '#^\d{1,2}/\d{1,2}/\d{4}#', '!d-m-Y' => '#^\d{1,2}-\d{1,2}-\d{4}#', '!d.m.Y' => '#^\d{1,2}\.\d{1,2}\.\d{4}#', '!Y-m-d' => '#^\d{4}-\d{2}-\d{2}#', '!d/m/y' => '#^\d{1,2}/\d{1,2}/\d{2}$#'] as $format => $pattern) {
            if (preg_match($pattern, $v, $m)) {
                $d = \DateTimeImmutable::createFromFormat($format, $m[0]);
                $errors = \DateTimeImmutable::getLastErrors();

                return false === $d || (false !== $errors && $errors['warning_count'] > 0) ? null : $d;
            }
        }

        return null;
    }

    /** « 1 234,500 », « 1.234,500 », « 1,234.500 », « -45.2 » → millimes */
    private static function amount(string $v): ?int
    {
        $v = preg_replace('/[^\d,.\-()]/u', '', $v) ?? '';
        $negative = str_starts_with($v, '-') || str_ends_with($v, '-') || str_starts_with($v, '(');
        $v = trim($v, '-()');
        if ('' === $v || !preg_match('/\d/', $v)) {
            return null;
        }
        $comma = strrpos($v, ',');
        $dot = strrpos($v, '.');
        if (false !== $comma && false !== $dot) {
            $v = $comma > $dot ? str_replace(['.', ','], ['', '.'], $v) : str_replace(',', '', $v);
        } else {
            // Un même signe répété sépare les milliers ; seul, c'est la virgule (le dinar a trois décimales)
            $sign = false !== $comma ? ',' : '.';
            $v = substr_count($v, $sign) > 1 ? str_replace($sign, '', $v) : str_replace(',', '.', $v);
        }
        $millimes = (int) round((float) $v * 1000);

        return abs($millimes) > 2_000_000_000 ? null : ($negative ? -$millimes : $millimes);
    }

    /**
     * Relevé et mouvements de la banque côte à côte, avec une proposition pour chaque ligne à pointer.
     *
     * @return array<string, mixed>
     */
    public function overview(Cafe $cafe, \DateTimeImmutable $today): array
    {
        /** @var list<BankLine> $lines */
        $lines = $this->em->getRepository(BankLine::class)->findBy(['cafe' => $cafe], ['date' => 'DESC', 'id' => 'DESC'], 1000);
        $moves = $this->bankMoves($cafe, $today);
        $used = [];
        foreach ($lines as $l) {
            foreach ($l->getMatches() as $k) {
                $used[$k] = true;
            }
        }
        $free = array_diff_key($moves, $used);
        $measured = $this->measuredRate($lines, $moves);
        $rate = $cafe->getCardFeeRate() ?? $measured;
        $rows = [];
        $proposed = [];
        foreach ($lines as $l) {
            $matched = array_values(array_intersect_key($moves, array_flip($l->getMatches())));
            // Mouvement supprimé depuis dans Mhasbi : la ligne revient à pointer
            $lost = \count($matched) < \count($l->getMatches());
            $state = $l->isIgnored() ? 'ignored' : ([] === $l->getMatches() || $lost ? 'todo' : 'done');
            $suggestion = 'todo' === $state ? $this->suggest($l, array_diff_key($free, $proposed), $rate) : null;
            foreach ($suggestion['keys'] ?? [] as $k) {
                $proposed[$k] = true;
            }
            $rows[] = ['id' => $l->getId(), 'date' => $l->getDate()->format('Y-m-d'), 'label' => $l->getLabel(), 'amount' => $l->getAmount(), 'state' => $state,
                'matches' => $matched, 'fee' => $l->getFeeExpense()?->getAmountPaid(), 'lost' => $lost, 'suggestion' => $suggestion];
        }
        $dates = array_column($rows, 'date');
        $from = [] === $dates ? null : min($dates);
        $to = [] === $dates ? null : max($dates);
        // Pas encore sur le relevé : chèque pas encaissé, carte pas encore versée, ou erreur de saisie
        $missing = null === $from ? [] : array_values(array_filter(array_diff_key($free, $proposed), static fn (array $m) => $m['date'] >= $from && $m['date'] <= $to));

        return [
            'lines' => $rows,
            'todo' => \count(array_filter($rows, static fn ($r) => 'todo' === $r['state'])),
            'sure' => \count(array_filter($rows, static fn ($r) => true === ($r['suggestion']['sure'] ?? false))),
            'from' => $from,
            'to' => $to,
            'missing' => $missing,
            'free' => array_values($free),
            'balance' => $this->compare($cafe, $lines),
            'cardFeeRate' => $cafe->getCardFeeRate(),
            'measuredFeeRate' => $measured,
        ];
    }

    /** Solde écrit sur le relevé comparé à celui de Mhasbi le même jour, quand le fichier donne les soldes. */
    private function compare(Cafe $cafe, array $lines): ?array
    {
        $with = array_values(array_filter($lines, static fn (BankLine $l) => null !== $l->getBalance()));
        if ([] === $with) {
            return null;
        }
        $day = $with[0]->getDate();
        $ofDay = array_values(array_filter($with, static fn (BankLine $l) => $l->getDate() == $day));
        // Le fichier va du plus ancien au plus récent, ou l'inverse : le dernier solde du jour est celui d'où l'on ne repart pas
        $last = $ofDay[0];
        foreach ($ofDay as $l) {
            $next = array_filter($ofDay, static fn (BankLine $o) => $o !== $l && $o->getBalance() - $o->getAmount() === $l->getBalance());
            if ([] === $next) {
                $last = $l;
                break;
            }
        }
        $mine = $this->treasury->balances($cafe, $day)['bank'];

        return ['date' => $day->format('Y-m-d'), 'statement' => $last->getBalance(), 'mhasbi' => $mine, 'gap' => $last->getBalance() - $mine];
    }

    /** Commission constatée sur les versements de cartes déjà pointés, en centièmes de pour cent. */
    private function measuredRate(array $lines, array $moves): ?int
    {
        $sales = $fees = 0;
        foreach ($lines as $l) {
            $cards = array_filter($l->getMatches(), static fn ($k) => str_starts_with($k, 'card:') && isset($moves[$k]));
            if ([] !== $cards) {
                $sales += array_sum(array_map(static fn ($k) => $moves[$k]['amount'], $cards));
                $fees += $l->getFeeExpense()?->getAmountPaid() ?? 0;
            }
        }

        return $sales > 0 ? (int) round($fees * 10_000 / $sales) : null;
    }

    /** @return array<string, array{key: string, date: string, account: string, amount: int, label: string}> */
    private function bankMoves(Cafe $cafe, \DateTimeImmutable $today): array
    {
        return array_column(array_filter($this->treasury->movements($cafe, $today), static fn ($m) => 'bank' === $m['account']), null, 'key');
    }

    /**
     * Mouvement au même montant et à une date proche ; à défaut, ventes par carte de jours qui se suivent dont la
     * somme, moins une commission plausible, donne la ligne. « sure » : une seule possibilité, au millime près.
     *
     * @return array{keys: list<string>, moves: list<array<string, mixed>>, fee: int, sure: bool}|null
     */
    private function suggest(BankLine $line, array $free, ?int $rate): ?array
    {
        $gap = static fn (array $m): int => (int) (new \DateTimeImmutable($m['date']))->diff($line->getDate())->format('%r%a');
        $exact = array_filter($free, static fn ($m) => $m['amount'] === $line->getAmount() && $gap($m) >= -self::DAYS_AFTER && $gap($m) <= self::DAYS_BEFORE);
        if ([] !== $exact) {
            // Des livraisons au même prix : le numéro de facture écrit par la banque départage
            $named = array_filter($exact, static fn ($m) => self::names($line->getLabel(), $m['label']));
            $exact = [] === $named ? $exact : $named;
            uasort($exact, static fn ($a, $b) => abs($gap($a)) <=> abs($gap($b)));
            $first = reset($exact);

            return ['keys' => [$first['key']], 'moves' => [$first], 'fee' => 0, 'sure' => 1 === \count($exact)];
        }
        if ($line->getAmount() <= 0) {
            return null;
        }
        $cards = array_values(array_filter($free, static fn ($m) => str_starts_with($m['key'], 'card:') && $gap($m) >= 0 && $gap($m) <= self::CARD_DELAY + self::CARD_DAYS));
        usort($cards, static fn ($a, $b) => strcmp($a['date'], $b['date']));
        // La banque verse le plus souvent des journées entières : elles passent avant un morceau de journée
        $best = $this->cardGroup($cards, $line, $rate, true) ?? $this->cardGroup($cards, $line, $rate, false);

        return null === $best ? null : ['keys' => array_column($best['moves'], 'key'), 'moves' => $best['moves'], 'fee' => $best['fee'], 'sure' => false];
    }

    /**
     * Ventes par carte qui se suivent et dont le total, commission déduite, fait le versement.
     *
     * @param list<array<string, mixed>> $cards
     *
     * @return array{moves: list<array<string, mixed>>, fee: int}|null
     */
    private function cardGroup(array $cards, BankLine $line, ?int $rate, bool $wholeDays): ?array
    {
        $best = null;
        foreach ($cards as $i => $first) {
            if ($wholeDays && ($cards[$i - 1]['date'] ?? null) === $first['date']) {
                continue;
            }
            $sum = 0;
            for ($j = $i; $j < \count($cards); ++$j) {
                if ((new \DateTimeImmutable($first['date']))->diff(new \DateTimeImmutable($cards[$j]['date']))->days >= self::CARD_DAYS) {
                    break;
                }
                $sum += $cards[$j]['amount'];
                $fee = $sum - $line->getAmount();
                if (($wholeDays && ($cards[$j + 1]['date'] ?? null) === $cards[$j]['date']) || $fee < 0 || $fee > $sum * self::MAX_FEE_SHARE) {
                    continue;
                }
                $error = null === $rate ? 0 : abs($fee - $sum * $rate / 10_000);
                if ($error > max(1_000, $sum * 0.005)) {
                    continue;
                }
                // Taux connu : la commission la plus proche de ce taux ; sinon les ventes les plus récentes
                $rank = [$error, -strtotime($cards[$j]['date']), $j - $i];
                if (null === $best || $rank < $best['rank']) {
                    $best = ['rank' => $rank, 'moves' => \array_slice($cards, $i, $j - $i + 1), 'fee' => $fee];
                }
            }
        }

        return $best;
    }

    /** Le libellé de la banque cite-t-il le numéro du mouvement (« FACTURE PIC-2430 ») ? */
    private static function names(string $bank, string $move): bool
    {
        $flat = static fn (string $v): string => (string) preg_replace('/[^A-Z0-9]/', '', mb_strtoupper($v));
        if (!preg_match('/n° (\S+)/u', $move, $m)) {
            return false;
        }
        $number = $flat($m[1]);

        return \strlen($number) >= 4 && str_contains($flat($bank), $number);
    }

    /**
     * Pointe une ligne avec des mouvements. Versement de cartes plus petit que les ventes : la différence est
     * notée en frais bancaires, à la date de la ligne. Tout autre écart est refusé.
     *
     * @param list<string> $keys
     */
    public function match(BankLine $line, array $keys, \DateTimeImmutable $today): void
    {
        $this->em->wrapInTransaction(function () use ($line, $keys, $today): void {
            $cafe = $line->getCafe();
            $this->em->lock($cafe, LockMode::PESSIMISTIC_WRITE);
            $moves = $this->bankMoves($cafe, $today);
            $keys = array_values(array_unique($keys));
            $picked = array_intersect_key($moves, array_flip($keys));
            if ([] === $keys || \count($picked) !== \count($keys)) {
                throw new BusinessRuleException(['Un mouvement choisi n\'existe plus : rechargez la page.']);
            }
            foreach ($this->em->getRepository(BankLine::class)->findBy(['cafe' => $cafe]) as $other) {
                if ($other !== $line && [] !== array_intersect($other->getMatches(), $keys)) {
                    throw new BusinessRuleException(['Un mouvement choisi est déjà pointé avec une autre ligne du relevé.']);
                }
            }
            $this->dropFee($line);
            $sum = array_sum(array_column($picked, 'amount'));
            $diff = $sum - $line->getAmount();
            $fee = null;
            if (0 !== $diff) {
                $onlyCards = [] === array_filter($keys, static fn ($k) => !str_starts_with($k, 'card:'));
                if (!$onlyCards || $diff < 0 || $diff > $sum * self::MAX_FEE_SHARE) {
                    throw new BusinessRuleException([sprintf('Les mouvements choisis font %s, la banque a noté %s : il manque %s.', Money::format($sum), Money::format($line->getAmount()), Money::format(abs($diff)))]);
                }
                $fee = $this->expense($line, $this->category($cafe), 'Commission sur les cartes', $diff);
                $keys[] = 'expense:'.$fee->getId();
            }
            $line->match($keys, $fee);
            $this->em->flush();
        });
    }

    /** Pointe toutes les lignes dont la proposition est sûre. */
    public function matchSure(Cafe $cafe, \DateTimeImmutable $today): int
    {
        $n = 0;
        foreach ($this->overview($cafe, $today)['lines'] as $r) {
            if (true === ($r['suggestion']['sure'] ?? false)) {
                $this->match($this->em->find(BankLine::class, $r['id']), $r['suggestion']['keys'], $today);
                ++$n;
            }
        }

        return $n;
    }

    /** Sortie que Mhasbi ne connaît pas encore (frais, abonnement, impôt) : notée en dépense et pointée d'un coup. */
    public function recordExpense(BankLine $line, ExpenseCategory $category, string $label): Expense
    {
        if ($line->getAmount() >= 0) {
            throw new BusinessRuleException(['Seule une sortie d\'argent peut être notée en dépense.']);
        }
        if ([] !== $line->getMatches()) {
            throw new BusinessRuleException(['Cette ligne est déjà pointée.']);
        }

        return $this->em->wrapInTransaction(function () use ($line, $category, $label): Expense {
            $expense = $this->expense($line, $category, $label, -$line->getAmount());
            $line->match(['expense:'.$expense->getId()], $expense);
            $this->em->flush();

            return $expense;
        });
    }

    /** Dépointe : la charge créée par le pointage est retirée. */
    public function unmatch(BankLine $line): void
    {
        $this->em->wrapInTransaction(function () use ($line): void {
            $this->dropFee($line);
            $line->unmatch();
            $this->em->flush();
        });
    }

    private function dropFee(BankLine $line): void
    {
        $fee = $line->getFeeExpense();
        if (null === $fee) {
            return;
        }
        $this->declared->assertOpen($line->getCafe(), $fee->getIncurredOn(), 'cette dépense');
        $line->unmatch();
        $this->em->remove($fee);
        $this->em->flush();
    }

    private function expense(BankLine $line, ExpenseCategory $category, string $label, int $amount): Expense
    {
        $this->declared->assertOpen($line->getCafe(), $line->getDate(), 'cette dépense');
        $expense = new Expense($category, mb_substr($label, 0, 160), $line->getDate(), $amount);
        $expense->markPaid($line->getDate(), PaymentMethod::BankTransfer);
        $this->em->persist($expense);
        $this->em->flush();

        return $expense;
    }

    private function category(Cafe $cafe): ExpenseCategory
    {
        $category = $this->em->getRepository(ExpenseCategory::class)->findOneBy(['cafe' => $cafe, 'name' => self::FEES]);
        if (null === $category) {
            $category = new ExpenseCategory($cafe, self::FEES, '627', true);
            $this->em->persist($category);
            $this->em->flush();
        }

        return $category;
    }
}
