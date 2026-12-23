<?php

namespace App\Service\Analytics;

use App\Entity\Article;
use App\Entity\Cafe;
use App\Entity\CashClosure;
use App\Entity\SaleLine;
use App\Entity\StockMovement;
use App\Enum\DocumentStatus;
use App\Exception\BusinessRuleException;
use App\Service\Document\ClosureValidator;
use App\Service\Stock\StockLedger;
use App\Service\Text;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Import d'un historique de ventes (tableur Excel .xlsx ou fichier .csv), une ligne par produit et par jour :
 * Date | Produit | Catégorie | Quantité | Prix TTC. Chaque journée devient une clôture « Historique » validée ;
 * les produits inconnus sont ajoutés à la carte. Réimporter le même fichier remplace les journées déjà importées.
 */
final class SalesHistoryImport
{
    public const REGISTER = 'Historique';
    private const MAX_ROWS = 100_000;

    public function __construct(
        private readonly EntityManagerInterface $em,
        private readonly ClosureValidator $validator,
        private readonly StockLedger $ledger,
    ) {
    }

    /** @return array{days: int, lines: int, revenue: int, created: int, from: string, to: string} */
    public function import(Cafe $cafe, string $path, string $filename): array
    {
        $rows = str_ends_with(strtolower($filename), '.csv') ? self::readCsv($path) : self::readXlsx($path);
        $header = array_map(static fn ($h) => Text::key((string) $h), array_shift($rows) ?? []);
        $col = static function (array $names) use ($header): ?int {
            foreach ($header as $i => $h) {
                foreach ($names as $n) {
                    if (str_contains($h, $n)) {
                        return $i;
                    }
                }
            }

            return null;
        };
        [$cDate, $cName, $cCat, $cQty, $cPrice] = [$col(['date', 'jour']), $col(['produit', 'article', 'designation']), $col(['categorie', 'famille']), $col(['quantite', 'qte', 'qty']), $col(['prix'])];
        if (null === $cDate || null === $cName || null === $cQty) {
            throw new BusinessRuleException(['La première ligne doit nommer les colonnes : Date, Produit, Catégorie, Quantité, Prix TTC.']);
        }
        if (\count($rows) > self::MAX_ROWS) {
            throw new BusinessRuleException([sprintf('Le fichier dépasse %d lignes : coupez-le en plusieurs fichiers.', self::MAX_ROWS)]);
        }

        // Carte actuelle, par nom
        $articles = [];
        foreach ($this->em->getRepository(Article::class)->findBy(['cafe' => $cafe]) as $a) {
            $articles[Text::key($a->getName())] = $a;
        }
        $days = [];
        $created = 0;
        $errors = [];
        foreach ($rows as $n => $row) {
            $name = trim((string) ($row[$cName] ?? ''));
            $qty = (int) round((float) str_replace(',', '.', (string) ($row[$cQty] ?? '0')));
            if ('' === $name || $qty <= 0) {
                continue;
            }
            $date = self::date($row[$cDate] ?? null);
            if (null === $date) {
                if (\count($errors) < 5) {
                    $errors[] = sprintf('Ligne %d : date illisible (« %s »).', $n + 2, (string) ($row[$cDate] ?? ''));
                }
                continue;
            }
            $price = null === $cPrice ? null : (int) round((float) str_replace([',', ' '], ['.', ''], (string) ($row[$cPrice] ?? '')) * 1000);
            $key = Text::key($name);
            if (!isset($articles[$key])) {
                $category = null === $cCat ? '' : trim((string) ($row[$cCat] ?? ''));
                $articles[$key] = (new Article($cafe, mb_substr($name, 0, 120), max(0, (int) $price)))->setCategory('' === $category ? 'À classer' : mb_substr($category, 0, 60))->setVatRate(19);
                $this->em->persist($articles[$key]);
                ++$created;
            }
            $article = $articles[$key];
            // Produit déjà à la carte sans catégorie : celle du fichier
            if (null !== $cCat && \in_array($article->getCategory(), [null, '', 'À classer'], true) && '' !== trim((string) ($row[$cCat] ?? ''))) {
                $article->setCategory(mb_substr(trim((string) $row[$cCat]), 0, 60));
            }
            $unit = null !== $price && $price > 0 ? $price : $article->getPrice();
            $line = &$days[$date->format('Y-m-d')][$key];
            $line ??= ['article' => $article, 'name' => $name, 'qty' => 0, 'amount' => 0];
            $line['qty'] += $qty;
            $line['amount'] += $qty * $unit;
            unset($line);
        }
        if ([] !== $errors) {
            throw new BusinessRuleException($errors);
        }
        if ([] === $days) {
            throw new BusinessRuleException(['Aucune vente trouvée dans le fichier (quantités vides ou nulles).']);
        }
        ksort($days);
        $this->em->flush();

        // Les journées déjà importées sont remplacées
        $from = new \DateTimeImmutable(array_key_first($days));
        $to = new \DateTimeImmutable(array_key_last($days));
        $old = $this->em->getRepository(CashClosure::class)->createQueryBuilder('c')
            ->where('c.cafe = :cafe AND c.register = :r AND c.businessDate BETWEEN :a AND :b')
            ->setParameter('cafe', $cafe)->setParameter('r', self::REGISTER)->setParameter('a', $from)->setParameter('b', $to)->getQuery()->getResult();
        foreach ($old as $closure) {
            foreach ($this->em->getRepository(StockMovement::class)->findBy(['closure' => $closure]) as $movement) {
                $this->ledger->cancel($movement);
            }
            $this->em->remove($closure);
        }
        $this->em->flush();

        $lines = 0;
        $revenue = 0;
        $i = 0;
        foreach ($days as $day => $items) {
            $closure = (new CashClosure($cafe, self::REGISTER))->setBusinessDate(new \DateTimeImmutable($day));
            $total = 0;
            foreach ($items as $item) {
                $closure->addLine((new SaleLine(mb_substr($item['name'], 0, 255), $item['qty'], $item['amount']))->setArticle($item['article']));
                $total += $item['amount'];
                ++$lines;
            }
            $closure->setAmounts($total, $total, 0);
            $closure->setCountedCash($total);
            $closure->setStatus(DocumentStatus::ToVerify);
            $this->em->persist($closure);
            $this->validator->validate($closure);
            $revenue += $total;
            if (0 === ++$i % 30) {
                $this->em->flush();
            }
        }
        $this->em->flush();

        return ['days' => \count($days), 'lines' => $lines, 'revenue' => $revenue, 'created' => $created, 'from' => $from->format('Y-m-d'), 'to' => $to->format('Y-m-d')];
    }

    private static function date(mixed $value): ?\DateTimeImmutable
    {
        $value = trim((string) $value);
        if (is_numeric($value) && (float) $value > 20000 && (float) $value < 80000) {
            // Date Excel : nombre de jours depuis le 30/12/1899
            return (new \DateTimeImmutable('1899-12-30'))->modify(sprintf('+%d days', (int) $value));
        }
        foreach (['!Y-m-d', '!d/m/Y', '!d-m-Y', '!d.m.Y', '!Y-m-d H:i:s', '!d/m/y'] as $format) {
            $d = \DateTimeImmutable::createFromFormat($format, $value);
            if (false !== $d && $d->format('Y') > 2000) {
                return $d;
            }
        }

        return null;
    }

    /** @return list<list<string>> */
    private static function readCsv(string $path): array
    {
        $content = (string) file_get_contents($path);
        $content = preg_replace('/^\xEF\xBB\xBF/', '', $content) ?? $content;
        $first = strtok($content, "\n") ?: '';
        $sep = substr_count($first, ';') > substr_count($first, ',') ? ';' : (substr_count($first, "\t") > 0 ? "\t" : ',');
        $rows = [];
        foreach (preg_split('/\r?\n/', $content) ?: [] as $line) {
            if ('' !== trim($line)) {
                $rows[] = str_getcsv($line, $sep, '"', '');
            }
        }

        return $rows;
    }

    /**
     * Lecture minimale d'un .xlsx (première feuille) : valeurs des cellules, textes partagés compris.
     *
     * @return list<list<string>>
     */
    private static function readXlsx(string $path): array
    {
        $zip = new \ZipArchive();
        if (true !== $zip->open($path)) {
            throw new BusinessRuleException(['Fichier illisible : envoyez un tableur Excel (.xlsx) ou un fichier .csv.']);
        }
        $strings = [];
        if (false !== ($xml = $zip->getFromName('xl/sharedStrings.xml'))) {
            $doc = simplexml_load_string($xml, \SimpleXMLElement::class, LIBXML_NONET);
            foreach ($doc->si ?? [] as $si) {
                $text = (string) $si->t;
                foreach ($si->r ?? [] as $r) {
                    $text .= (string) $r->t;
                }
                $strings[] = $text;
            }
        }
        $sheet = $zip->getFromName('xl/worksheets/sheet1.xml');
        if (false === $sheet) {
            foreach (range(0, $zip->numFiles - 1) as $i) {
                $name = (string) $zip->getNameIndex($i);
                if (str_starts_with($name, 'xl/worksheets/sheet') && str_ends_with($name, '.xml')) {
                    $sheet = $zip->getFromName($name);
                    break;
                }
            }
        }
        $zip->close();
        if (false === $sheet) {
            throw new BusinessRuleException(['Aucune feuille trouvée dans ce fichier Excel.']);
        }
        $doc = simplexml_load_string($sheet, \SimpleXMLElement::class, LIBXML_NONET | LIBXML_COMPACT);
        $rows = [];
        foreach ($doc->sheetData->row ?? [] as $row) {
            $cells = [];
            foreach ($row->c as $c) {
                $ref = (string) $c['r'];
                $letters = preg_replace('/\d+/', '', $ref) ?? '';
                $index = 0;
                foreach (str_split($letters) as $ch) {
                    $index = $index * 26 + (\ord($ch) - 64);
                }
                $type = (string) $c['t'];
                $value = match ($type) {
                    's' => $strings[(int) $c->v] ?? '',
                    'inlineStr' => (string) $c->is->t,
                    default => (string) $c->v,
                };
                $cells[max(0, $index - 1)] = $value;
            }
            if ([] !== $cells) {
                $filled = array_fill(0, max(array_keys($cells)) + 1, '');
                $rows[] = array_replace($filled, $cells);
            }
        }

        return $rows;
    }
}
