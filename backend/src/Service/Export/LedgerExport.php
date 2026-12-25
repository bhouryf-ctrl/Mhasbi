<?php

namespace App\Service\Export;

use App\Entity\Cafe;
use App\Service\Accounting\GeneralLedger;
use App\Service\Accounting\Period;

/**
 * Dossier comptable d'une période, à envoyer au comptable ou à garder :
 * journal des écritures, grand livre, balance des comptes, état de résultat et bilan simplifiés.
 * CSV au format Excel français (séparateur « ; », virgule décimale, UTF-8 avec BOM) et une page imprimable.
 */
final class LedgerExport
{
    public function __construct(private readonly GeneralLedger $ledger)
    {
    }

    public function build(Cafe $cafe, Period $period, ?callable $payslips = null): string
    {
        $built = $this->ledger->entries($cafe, $period, $payslips);
        $entries = $built['entries'];
        $balance = GeneralLedger::balance($entries);
        $statements = GeneralLedger::statements($balance);
        $label = $period->from->format('m/Y').' – '.$period->to->format('m/Y');

        $path = tempnam(sys_get_temp_dir(), 'ledger');
        $zip = new \ZipArchive();
        if (true !== $zip->open($path, \ZipArchive::OVERWRITE)) {
            throw new \RuntimeException('Impossible de créer l\'archive.');
        }

        $rows = [];
        foreach ($entries as $e) {
            foreach ($e['lines'] as $l) {
                $rows[] = [$e['journal'], $e['journalLabel'], (string) $e['number'], self::date($e['date']), $e['ref'], $l['account'], $l['accountLabel'], $e['label'], self::dt($l['debit']), self::dt($l['credit'])];
            }
        }
        $zip->addFromString('1-journal-des-ecritures.csv', AccountingExport::csv(['Journal', 'Nom du journal', 'N° écriture', 'Date', 'Pièce', 'Compte', 'Intitulé du compte', 'Libellé', 'Débit', 'Crédit'], $rows));

        $rows = [];
        foreach ($balance as $a) {
            $running = 0;
            foreach ($entries as $e) {
                foreach ($e['lines'] as $l) {
                    if ($l['account'] !== $a['account']) {
                        continue;
                    }
                    $running += $l['debit'] - $l['credit'];
                    $rows[] = [$a['account'], $a['label'], self::date($e['date']), $e['journal'], $e['ref'], $e['label'], self::dt($l['debit']), self::dt($l['credit']), self::dt($running)];
                }
            }
            $rows[] = [$a['account'], 'Total '.$a['label'], '', '', '', '', self::dt($a['debit']), self::dt($a['credit']), self::dt($a['balance'])];
        }
        $zip->addFromString('2-grand-livre.csv', AccountingExport::csv(['Compte', 'Intitulé', 'Date', 'Journal', 'Pièce', 'Libellé', 'Débit', 'Crédit', 'Solde'], $rows));

        $rows = array_map(static fn (array $a) => [$a['account'], $a['label'], self::dt($a['debit']), self::dt($a['credit']),
            self::dt(max(0, $a['balance'])), self::dt(max(0, -$a['balance']))], $balance);
        $rows[] = ['', 'Totaux', self::dt(array_sum(array_column($balance, 'debit'))), self::dt(array_sum(array_column($balance, 'credit'))),
            self::dt(array_sum(array_map(static fn ($a) => max(0, $a['balance']), $balance))), self::dt(array_sum(array_map(static fn ($a) => max(0, -$a['balance']), $balance)))];
        $zip->addFromString('3-balance-des-comptes.csv', AccountingExport::csv(['Compte', 'Intitulé', 'Total débit', 'Total crédit', 'Solde débiteur', 'Solde créditeur'], $rows));

        $income = $statements['income'];
        $rows = [['Produits', '', '']];
        foreach ($income['products'] as $p) {
            $rows[] = [$p['account'], $p['label'], self::dt($p['amount'])];
        }
        $rows[] = ['', 'Total des produits', self::dt($income['revenue'])];
        $rows[] = ['Charges', '', ''];
        foreach ($income['charges'] as $c) {
            $rows[] = [$c['account'], $c['label'], self::dt($c['amount'])];
        }
        $rows[] = ['', 'Total des charges', self::dt($income['totalCharges'])];
        $rows[] = ['', $income['result'] >= 0 ? 'Résultat (bénéfice)' : 'Résultat (perte)', self::dt($income['result'])];
        $zip->addFromString('4-etat-de-resultat.csv', AccountingExport::csv(['Compte', 'Poste', 'Montant'], $rows));

        $sheet = $statements['balanceSheet'];
        $rows = [['Actif (ce que l\'établissement possède ou doit recevoir)', '', '']];
        foreach ($sheet['assets'] as $a) {
            $rows[] = [$a['account'], $a['label'], self::dt($a['amount'])];
        }
        $rows[] = ['', 'Total actif', self::dt($sheet['totalAssets'])];
        $rows[] = ['Passif (ce que l\'établissement doit, et son résultat)', '', ''];
        foreach ($sheet['liabilities'] as $l) {
            $rows[] = [$l['account'], $l['label'], self::dt($l['amount'])];
        }
        $rows[] = ['', 'Total passif', self::dt($sheet['totalLiabilities'])];
        $zip->addFromString('5-bilan-simplifie.csv', AccountingExport::csv(['Compte', 'Poste', 'Montant'], $rows));

        $zip->addFromString('dossier-comptable.html', $this->html($cafe, $label, $balance, $statements, \count($entries), $built['warnings']));
        $zip->addFromString('LISEZMOI.txt', "Dossier comptable Mhasbi – {$cafe->getName()} – {$label}\r\n"
            ."Écritures générées automatiquement à partir des ventes, factures, dépenses, paies clôturées et virements validés.\r\n"
            ."Montants en dinars tunisiens. Comptes du système comptable tunisien proposés par Mhasbi, à vérifier par un expert-comptable.\r\n"
            ."Ce dossier ne remplace pas les états financiers annuels déposés officiellement.\r\n"
            .($built['warnings'] ? "\r\nÀ savoir :\r\n- ".implode("\r\n- ", $built['warnings'])."\r\n" : ''));
        $zip->close();

        return $path;
    }

    /**
     * @param list<array<string, mixed>> $balance
     * @param array<string, mixed>       $statements
     * @param list<string>               $warnings
     */
    private function html(Cafe $cafe, string $label, array $balance, array $statements, int $count, array $warnings): string
    {
        $e = static fn (?string $s) => htmlspecialchars((string) $s, \ENT_QUOTES);
        $m = static fn (int $v) => number_format($v / 1000, 3, ',', ' ').' DT';
        $table = static function (array $rows, string $total, int $sum) use ($e, $m): string {
            $html = '<table>';
            foreach ($rows as $r) {
                $html .= '<tr><td class="n">'.$e($r['account']).'</td><td>'.$e($r['label']).'</td><td class="r">'.$m($r['amount']).'</td></tr>';
            }

            return $html.'<tr class="t"><td></td><td>'.$e($total).'</td><td class="r">'.$m($sum).'</td></tr></table>';
        };
        $income = $statements['income'];
        $sheet = $statements['balanceSheet'];
        $bal = '<table><tr><th>Compte</th><th>Intitulé</th><th class="r">Débit</th><th class="r">Crédit</th><th class="r">Solde</th></tr>';
        foreach ($balance as $a) {
            $bal .= '<tr><td class="n">'.$e($a['account']).'</td><td>'.$e($a['label']).'</td><td class="r">'.$m($a['debit']).'</td><td class="r">'.$m($a['credit']).'</td><td class="r">'.$m($a['balance']).'</td></tr>';
        }
        $bal .= '<tr class="t"><td></td><td>Totaux</td><td class="r">'.$m(array_sum(array_column($balance, 'debit'))).'</td><td class="r">'.$m(array_sum(array_column($balance, 'credit'))).'</td><td></td></tr></table>';
        $warn = $warnings ? '<div class="w">'.implode('<br>', array_map($e, $warnings)).'</div>' : '';

        return '<!DOCTYPE html><html lang="fr"><head><meta charset="utf-8"><title>Dossier comptable '.$e($cafe->getName()).'</title><style>'
            .'body{font:14px/1.45 system-ui,sans-serif;margin:32px;color:#1d2433}h1{font-size:22px;margin:0}h2{font-size:17px;margin:28px 0 8px}'
            .'table{border-collapse:collapse;width:100%}td,th{padding:5px 8px;border-bottom:1px solid #dde2ea;text-align:left}th{font-size:12px;color:#5b6475}'
            .'.r{text-align:right;white-space:nowrap}.n{width:70px;color:#5b6475}.t td{font-weight:700;border-top:2px solid #1d2433}'
            .'.w{background:#fff4e0;padding:10px 12px;border-radius:8px;margin-top:14px}.s{color:#5b6475;font-size:12px}'
            .'.res{font-size:18px;font-weight:700;margin-top:10px}@media print{body{margin:12mm}h2{break-after:avoid}}</style></head><body>'
            .'<h1>Dossier comptable – '.$e($cafe->getName()).'</h1><div class="s">Période '.$e($label).($cafe->getTaxId() ? ' · Matricule fiscal '.$e($cafe->getTaxId()) : '').' · '.$count.' écritures</div>'.$warn
            .'<h2>État de résultat</h2>'.$table($income['products'], 'Total des produits', $income['revenue'])
            .$table($income['charges'], 'Total des charges', $income['totalCharges'])
            .'<div class="res">'.($income['result'] >= 0 ? 'Bénéfice : ' : 'Perte : ').$m($income['result']).'</div>'
            .'<h2>Bilan simplifié</h2><h3>Actif</h3>'.$table($sheet['assets'], 'Total actif', $sheet['totalAssets'])
            .'<h3>Passif</h3>'.$table($sheet['liabilities'], 'Total passif', $sheet['totalLiabilities'])
            .'<h2>Balance des comptes</h2>'.$bal
            .'<p class="s">Écritures générées par Mhasbi à partir des documents validés. Comptes du système comptable tunisien proposés, à vérifier par un expert-comptable. Ce dossier ne remplace pas les états financiers annuels déposés officiellement.</p>'
            .'</body></html>';
    }

    private static function dt(int $millimes): string
    {
        return number_format($millimes / 1000, 3, ',', '');
    }

    private static function date(string $iso): string
    {
        return (new \DateTimeImmutable($iso))->format('d/m/Y');
    }
}
