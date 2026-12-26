<?php

namespace App\Service\Export;

use App\Entity\Cafe;
use App\Service\Accounting\AccountingReport;
use App\Service\Accounting\Period;
use App\Service\Storage\DocumentStorage;

/**
 * Export mensuel pour le comptable : journaux des achats, des ventes et des charges,
 * TVA du mois, et images des factures, dans une archive ZIP.
 * CSV au format Excel français : séparateur « ; », virgule décimale, UTF-8 avec BOM.
 */
final class AccountingExport
{
    public function __construct(
        private readonly AccountingReport $report,
        private readonly DocumentStorage $storage,
    ) {
    }

    /** Construit l'archive et renvoie le chemin du fichier temporaire. */
    public function build(Cafe $cafe, Period $period): string
    {
        $path = tempnam(sys_get_temp_dir(), 'export');
        $zip = new \ZipArchive();
        if (true !== $zip->open($path, \ZipArchive::OVERWRITE)) {
            throw new \RuntimeException('Impossible de créer l\'archive.');
        }

        $zip->addFromString('journal-achats.csv', self::csv(
            ['Date', 'Fournisseur', 'N° facture', 'Nature', 'Catégorie', 'Compte', 'HT', 'TVA', 'Timbre', 'TTC', 'Échéance', 'Payée le', 'Mode de paiement', 'Déjà payé', 'Reste à payer'],
            array_map(static fn (array $r) => [
                $r['date'], $r['supplier'], $r['number'], 'goods' === $r['kind'] ? 'Marchandises' : 'Frais généraux',
                $r['category'], $r['accountCode'], self::dt($r['totalExclTax']), self::dt($r['vat']), self::dt($r['stampDuty']),
                self::dt($r['totalInclTax']), $r['dueDate'], $r['paidOn'], $r['paymentMethod'],
                self::dt($r['paidAmount']), self::dt($r['remaining']),
            ], $this->report->purchaseJournal($cafe, $period)),
        ));

        $zip->addFromString('journal-ventes.csv', self::csv(
            ['Date', 'Caisse', 'TTC', 'TVA collectée', 'HT', 'Espèces', 'Carte'],
            array_map(static fn (array $r) => [
                $r['date'], $r['register'], self::dt($r['totalInclTax']), self::dt($r['vat']), self::dt($r['totalExclTax']),
                self::dt($r['cash']), self::dt($r['card']),
            ], $this->report->salesJournal($cafe, $period)),
        ));

        $zip->addFromString('journal-charges.csv', self::csv(
            ['Date', 'Libellé', 'Catégorie', 'Compte', 'HT', 'TVA', 'TTC', 'Échéance', 'Payée le', 'Mode de paiement'],
            array_map(static fn (array $r) => [
                $r['date'], $r['label'], $r['category'], $r['accountCode'], self::dt($r['totalExclTax']), self::dt($r['vat']),
                self::dt($r['totalInclTax']), $r['dueDate'], $r['paidOn'], $r['paymentMethod'],
            ], $this->report->expenseJournal($cafe, $period)),
        ));

        $vat = $this->report->vat($cafe, $period);
        $zip->addFromString('tva.csv', self::csv(['Période', 'TVA collectée', 'TVA déductible', 'TVA à payer'], [
            [$period->label(), self::dt($vat['collected']), self::dt($vat['deductible']), self::dt($vat['due'])],
        ]));

        foreach ($this->report->invoices($cafe, $period) as $invoice) {
            foreach ($invoice->getPages() as $n => $key) {
                try {
                    $content = $this->storage->read($key);
                } catch (\RuntimeException) {
                    continue; // image archivée ou supprimée : les données lues restent dans les journaux
                }
                $zip->addFromString(sprintf(
                    'factures/%s_%s_%s_p%d.%s',
                    $invoice->getIssuedOn()->format('Y-m-d'),
                    self::slug($invoice->getSupplier()?->getName() ?? 'fournisseur'),
                    self::slug($invoice->getNumber() ?? (string) $invoice->getId()),
                    $n + 1,
                    pathinfo($key, \PATHINFO_EXTENSION),
                ), $content);
            }
        }

        $zip->addFromString('LISEZMOI.txt', "Export Mhasbi – {$cafe->getName()} – {$period->label()}\r\n"
            ."Montants en dinars tunisiens. Les comptes sont des propositions à vérifier par le comptable.\r\n"
            ."Ces chiffres sont préparés par l'application et ne remplacent pas une comptabilité officielle.\r\n");
        $zip->close();

        return $path;
    }

    /**
     * @param list<string>             $header
     * @param list<list<string|null>> $rows
     */
    public static function csv(array $header, array $rows): string
    {
        $out = fopen('php://temp', 'r+');
        fwrite($out, "\u{FEFF}");
        fputcsv($out, $header, ';', '"', '');
        foreach ($rows as $row) {
            fputcsv($out, array_map(static fn ($v) => self::safe($v), $row), ';', '"', '');
        }
        rewind($out);
        $csv = stream_get_contents($out);
        fclose($out);

        return $csv;
    }

    /** Neutralise les formules Excel (=, +, -, @) injectées par un libellé lu sur un document. */
    private static function safe(?string $value): string
    {
        $value ??= '';
        if ('' !== $value && str_contains('=+-@', $value[0]) && !is_numeric(str_replace(',', '.', $value))) {
            return "'".$value;
        }

        return $value;
    }

    private static function dt(?int $millimes): ?string
    {
        return null === $millimes ? null : number_format($millimes / 1000, 3, ',', '');
    }

    private static function slug(string $text): string
    {
        $ascii = transliterator_transliterate('Any-Latin; Latin-ASCII; Lower()', $text) ?: $text;

        return trim(preg_replace('/[^a-z0-9]+/', '-', strtolower($ascii)) ?? 'doc', '-') ?: 'doc';
    }
}
