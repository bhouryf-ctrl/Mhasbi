<?php

namespace App\Service\Document;

use App\Entity\CashClosure;
use App\Entity\Invoice;
use App\Repository\CashClosureRepository;
use App\Service\Money;

/**
 * Contrôles de cohérence automatiques et champs de faible confiance.
 * Seuls les points renvoyés ici sont montrés au gérant ; le reste est pré-validé.
 */
final class DocumentChecker
{
    /** En dessous de cette confiance, un champ lu est signalé. */
    public const CONFIDENCE_THRESHOLD = 0.85;

    /** Points d'une clôture qui rendraient les ventes fausses : le gérant les corrige ou les confirme. */
    public const TO_CONFIRM = ['totalCollected', 'cashAmount', 'ticketDate', 'sameTicket', 'otherTicket', 'otherSales', 'photoGap'];

    /** Clé de certitude d'un ticket en plusieurs photos : « gap.2.3 », rien ne prouve que la photo 3 suit la photo 2 */
    public const GAP = 'gap.';

    /** @param ?CashClosureRepository $closures sans elle, les ventes déjà enregistrées ne sont pas comparées */
    public function __construct(private readonly ?CashClosureRepository $closures = null)
    {
    }

    private const LABELS = [
        'businessDate' => 'Date du ticket', 'totalCollected' => 'Total encaissé', 'cashAmount' => 'Espèces', 'cardAmount' => 'Carte',
        'supplier' => 'Fournisseur', 'number' => 'Numéro de facture', 'issuedOn' => 'Date',
        'totalExclTax' => 'Total HT', 'totalTax' => 'TVA', 'totalInclTax' => 'Total TTC',
        'designation' => 'désignation', 'quantity' => 'quantité', 'unit' => 'unité',
        'unitPrice' => 'prix unitaire', 'total' => 'total', 'label' => 'libellé', 'amount' => 'montant',
    ];

    /** @return list<Issue> */
    public function checkInvoice(Invoice $invoice): array
    {
        $issues = [];
        foreach ($invoice->getConfidence() as $field => $confidence) {
            if ($confidence < self::CONFIDENCE_THRESHOLD) {
                $issues[] = new Issue($field, sprintf('%s : lecture incertaine, à vérifier.', self::LABELS[$field] ?? $field));
            }
        }
        if (null === $invoice->getSupplier()) {
            $issues[] = new Issue('supplier', 'Fournisseur à choisir.');
        }
        if (null === $invoice->getNumber() || '' === $invoice->getNumber()) {
            $issues[] = new Issue('number', 'Numéro de facture manquant.');
        }
        if (null === $invoice->getIssuedOn()) {
            $issues[] = new Issue('issuedOn', 'Date de facture manquante.');
        }
        if ($invoice->isOverhead() && null === $invoice->getCategory()) {
            $issues[] = new Issue('category', 'Catégorie de charge à choisir.');
        }

        $sum = 0;
        foreach ($invoice->getLines() as $i => $line) {
            $sum += $line->getTotal();
            foreach ($line->getConfidence() as $field => $confidence) {
                if ($confidence < self::CONFIDENCE_THRESHOLD) {
                    $issues[] = new Issue("lines.$i.$field", sprintf('Ligne %d, %s : lecture incertaine, à vérifier.', $i + 1, self::LABELS[$field] ?? $field));
                }
            }
            $expected = (int) round($line->getQuantity() * $line->getUnitPrice());
            if (!self::close($expected, $line->getTotal())) {
                $issues[] = new Issue("lines.$i.total", sprintf(
                    'Ligne %d : quantité × prix = %s, mais le total lu est %s.',
                    $i + 1,
                    Money::format($expected),
                    Money::format($line->getTotal()),
                ));
            }
            if (!$invoice->isOverhead() && $line->isTracked() && (null === $line->getProduct() || null === $line->getConversion())) {
                $issues[] = new Issue("lines.$i.product", sprintf('Ligne %d (« %s ») : produit à associer.', $i + 1, $line->getDesignation()));
            }
        }

        if (null !== $invoice->getTotalExclTax() && !$invoice->getLines()->isEmpty() && !self::close($sum, $invoice->getTotalExclTax())) {
            $issues[] = new Issue('totalExclTax', sprintf(
                'La somme des lignes (%s) ne correspond pas au total HT (%s).',
                Money::format($sum),
                Money::format($invoice->getTotalExclTax()),
            ));
        }
        if (null !== $invoice->getTotalExclTax() && null !== $invoice->getTotalTax() && null !== $invoice->getTotalInclTax()) {
            $computed = $invoice->getTotalExclTax() + $invoice->getTotalTax() + $invoice->getStampDuty();
            if (!self::close($computed, $invoice->getTotalInclTax())) {
                $issues[] = new Issue('totalInclTax', sprintf(
                    'HT + TVA + timbre = %s, mais le TTC lu est %s.',
                    Money::format($computed),
                    Money::format($invoice->getTotalInclTax()),
                ));
            }
        }

        return $issues;
    }

    /**
     * Ce qui rendrait le stock ou la dette faux sans bloquer : montants qui ne se recoupent pas, produit reçu à 0,000.
     * Validé seulement si le gérant le confirme (produit offert, arrondi du fournisseur…).
     *
     * @return list<string>
     */
    public function invoiceWarnings(Invoice $invoice): array
    {
        $warnings = [];
        foreach ($this->checkInvoice($invoice) as $issue) {
            if (\in_array($issue->field, ['totalExclTax', 'totalInclTax'], true) || preg_match('/^lines\.\d+\.total$/', $issue->field)) {
                if (!str_contains($issue->message, 'lecture incertaine')) {
                    $warnings[] = $issue->message;
                }
            }
        }
        foreach ($invoice->isOverhead() ? [] : $invoice->getLines() as $i => $line) {
            if ($line->isTracked() && 0 === $line->getTotal() && $line->getQuantity() > 0) {
                $warnings[] = sprintf('Ligne %d (« %s ») : reçu à %s, le coût du produit serait faux.', $i + 1, $line->getDesignation(), Money::format(0));
            }
        }

        return $warnings;
    }

    /** @return list<Issue> */
    public function checkClosure(CashClosure $closure): array
    {
        $issues = [];
        if (null === $closure->getBusinessDate()) {
            $issues[] = new Issue('businessDate', 'Date de clôture manquante.');
        }
        $ticket = $closure->isTicket() || $closure->isCheck();
        foreach ($closure->getConfidence() as $field => $confidence) {
            if (str_starts_with($field, self::GAP)) {
                continue;
            }
            if ($confidence < self::CONFIDENCE_THRESHOLD) {
                $issues[] = new Issue('read.'.$field, sprintf('%s : lecture incertaine, à vérifier.', self::LABELS[$field] ?? $field));
            }
        }
        if (null === $closure->getTotalCollected() && $closure->getLines()->isEmpty()) {
            $issues[] = new Issue('totalMissing', 'Écrivez le total du ticket.');
        }
        array_push($issues, ...$this->ticketIssues($closure));

        $sum = 0;
        $unpriced = 0;
        foreach ($closure->getLines() as $i => $line) {
            foreach ($line->getConfidence() as $field => $confidence) {
                if ($confidence < self::CONFIDENCE_THRESHOLD) {
                    $issues[] = new Issue("lines.$i.$field", 'line' === $field
                        ? sprintf('« %s » : lecture incertaine, à vérifier.', $line->getLabel())
                        : sprintf('« %s », %s : lecture incertaine, à vérifier.', $line->getLabel(), self::LABELS[$field] ?? $field));
                }
            }
            if (null === $line->getArticle()) {
                $issues[] = new Issue("lines.$i.article", sprintf('« %s » : nouvel article, il sera ajouté à vos articles à la validation (ou associez-le à un article existant).', $line->getLabel()));
            } elseif (!$line->getArticle()->hasRecipe()) {
                $issues[] = new Issue("lines.$i.article", sprintf('« %s » n\'est relié à aucun produit du stock : ses ventes ne sortiront rien du stock.', $line->getArticle()->getName()));
            }
            if (null === $line->getAmount()) {
                ++$unpriced;
            } else {
                $sum += $line->getAmount();
            }
        }

        $total = $closure->getTotalCollected();
        $count = $closure->getLines()->count();
        // Ticket d'une autre caisse : au millime près, car une seule ligne oubliée sur cent passerait sous les 0,5 %
        $equal = null !== $total && 0 === $unpriced && $count > 0 && ($ticket ? abs($sum - $total) <= 10 : self::close($sum, $total));
        if (!$equal) {
            foreach (array_keys($closure->getConfidence()) as $key) {
                if (str_starts_with($key, self::GAP)) {
                    [, $after, $before] = explode('.', $key);
                    $issues[] = new Issue('photoGap', sprintf('Les photos %s et %s ne se touchent pas : il manque peut-être des lignes entre les deux. Ajoutez une photo de ce morceau.', $after, $before));
                }
            }
        }
        if ($ticket && $unpriced > 0 && $unpriced < $count) {
            $issues[] = new Issue('lineAmounts', sprintf('Montant manquant sur %d ligne(s) du ticket : la somme ne peut pas être comparée au total.', $unpriced));
        }
        if ($ticket && !$equal && 0 === $unpriced && null !== $total && $count > 0) {
            $issues[] = new Issue('totalCollected', sprintf($sum < $total
                ? 'Il manque %s : les lignes lues font %s, le ticket affiche %s. Une ligne n\'a peut-être pas été lue.'
                : 'Il y a %s de trop : les lignes lues font %s, le ticket affiche %s. Une ligne est peut-être comptée deux fois, ou le ticket déduit une remise.',
                Money::format(abs($total - $sum)), Money::format($sum), Money::format($total)));
        } elseif (!$equal && 0 === $unpriced && null !== $total && $count > 0) {
            $issues[] = new Issue('totalCollected', sprintf(
                'La somme des ventes (%s) ne correspond pas au total encaissé (%s).',
                Money::format($sum),
                Money::format($closure->getTotalCollected()),
            ));
        }
        if (null !== $closure->getTotalCollected() && null !== $closure->getCashAmount() && null !== $closure->getCardAmount()
            && !self::close($closure->getCashAmount() + $closure->getCardAmount() + $closure->getOpenAmount(), $closure->getTotalCollected())) {
            $issues[] = new Issue('cashAmount', 'Espèces + carte ne correspondent pas au total encaissé.');
        }

        return $issues;
    }

    /** @return list<Issue> ticket d'un autre jour, déjà enregistré, ou qui s'ajoute à des ventes saisies dans Mhasbi */
    private function ticketIssues(CashClosure $closure): array
    {
        if (!$closure->isTicket() && !$closure->isCheck()) {
            return [];
        }
        $issues = [];
        $day = $closure->getBusinessDate();
        $printed = $closure->getTicketDate();
        if (null !== $day && null !== $printed && $day->format('Y-m-d') !== $printed->format('Y-m-d')) {
            $issues[] = new Issue('ticketDate', sprintf('Le ticket porte la date du %s, mais la journée choisie est le %s.', $printed->format('d/m/Y'), $day->format('d/m/Y')));
        }
        if (null !== $same = $this->closures?->findSameTicket($closure)) {
            $issues[] = new Issue('sameTicket', sprintf(
                'Ce ticket semble déjà enregistré : « %s » du %s, %s.',
                $same->getRegister(), $same->getBusinessDate()?->format('d/m/Y') ?? '?', Money::format($same->getTicketCheck()['total'] ?? $same->getTotalCollected() ?? 0),
            ));
        } elseif (null !== $this->closures?->otherCheck($closure)) {
            $issues[] = new Issue('otherTicket', 'Un autre ticket a déjà été envoyé pour cette journée. Gardez un seul ticket par jour, celui de la fermeture.');
        }
        if ([] !== $others = $this->closures?->otherSales($closure) ?? []) {
            $issues[] = new Issue('otherSales', sprintf(
                'Des ventes sont déjà enregistrées ce jour-là : %s. Si le ticket couvre toute la journée, elles seraient comptées deux fois.',
                implode(', ', array_map(static fn (CashClosure $c) => sprintf('« %s » %s', $c->getRegister(), Money::format($c->getTotalCollected() ?? 0)), $others)),
            ));
        }

        return $issues;
    }

    /** Écart toléré : arrondis de 10 millimes ou 0,5 %. */
    private static function close(int $a, int $b): bool
    {
        return abs($a - $b) <= max(10, (int) round(abs($b) * 0.005));
    }
}
