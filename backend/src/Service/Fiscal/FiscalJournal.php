<?php

namespace App\Service\Fiscal;

use App\Entity\Cafe;
use App\Entity\FiscalEntry;
use App\Entity\RegisterTicket;
use App\Entity\TableOrder;
use App\Entity\User;
use App\Enum\OrderStatus;
use App\Exception\BusinessRuleException;
use Doctrine\DBAL\Connection;
use Doctrine\DBAL\LockMode;
use Doctrine\ORM\EntityManagerInterface;
use Symfony\Bundle\SecurityBundle\Security;

/**
 * Journal de caisse et clôture Z, d'après le décret n° 2019-1126 (art. 4 : rien ne se modifie ni ne s'efface ;
 * art. 6 : rapport de clôture chaque jour).
 *
 * Ce n'est PAS encore une caisse homologuée : pas de signature, de QR code réglementaire ni d'envoi au ministère.
 * Les tickets restent marqués « non fiscal » tant que Mhasbi n'est pas homologué (docs/homologation-caisse.md).
 */
final class FiscalJournal
{
    public function __construct(
        private readonly EntityManagerInterface $em,
        private readonly Connection $db,
        private readonly Security $security,
    ) {
    }

    /** @param array<string, mixed> $payload */
    public function record(Cafe $cafe, string $type, ?string $document, int $amount, array $payload = []): FiscalEntry
    {
        return $this->em->wrapInTransaction(function () use ($cafe, $type, $document, $amount, $payload): FiscalEntry {
            // Une écriture à la fois par établissement : les numéros se suivent sans trou
            $this->em->lock($cafe, LockMode::PESSIMISTIC_WRITE);
            $last = $this->db->fetchAssociative('SELECT seq, hash FROM fiscal_entry WHERE cafe_id = :cafe ORDER BY seq DESC LIMIT 1', ['cafe' => $cafe->getId()]);
            $user = $this->security->getUser();
            $entry = new FiscalEntry($cafe, (int) ($last['seq'] ?? 0) + 1, $type, $document, $amount,
                ['by' => $user instanceof User ? $user->getDisplayName() : 'Mhasbi'] + $payload, $last['hash'] ?? str_repeat('0', 64));
            $this->em->persist($entry);
            $this->em->flush();

            return $entry;
        });
    }

    public static function till(RegisterTicket $t): string
    {
        return sprintf('C-%06d', $t->getTicketNumber());
    }

    public static function table(TableOrder $o): string
    {
        return sprintf('T-%06d', (int) $o->getTicketNumber());
    }

    public function tillSale(RegisterTicket $t): void
    {
        $this->record($t->getCafe(), FiscalEntry::SALE, self::till($t), $t->getTotal(), self::tillContent($t));
    }

    public function tillCancel(RegisterTicket $t): void
    {
        $this->record($t->getCafe(), FiscalEntry::CANCEL, self::till($t), -$t->getTotal(), self::tillContent($t) + ['reason' => $t->getReason()]);
    }

    /** Commande réglée, servie ou notée impayée : c'est là que la vente est faite */
    public function tableSale(TableOrder $o): void
    {
        $this->record($o->getCafe(), FiscalEntry::SALE, self::table($o), $o->getNet(), self::tableContent($o));
    }

    public function tableCancel(TableOrder $o, bool $sold): void
    {
        $this->record($o->getCafe(), $sold ? FiscalEntry::CANCEL : FiscalEntry::ORDER_CANCEL, self::table($o), $sold ? -$o->getNet() : 0, self::tableContent($o) + ['reason' => $o->getReason()]);
    }

    public function order(TableOrder $o, string $type = FiscalEntry::ORDER, ?string $note = null): void
    {
        // Pas encore d'argent : le montant de la commande est dans le détail
        $this->record($o->getCafe(), $type, self::table($o), 0, ['total' => $o->getNet(), 'lines' => self::tableContent($o)['lines']] + (null === $note ? [] : ['note' => $note]));
    }

    /** @param array<string, int> $from parts d'avant, par moyen */
    public function paymentChange(Cafe $cafe, string $document, array $from, array $to): void
    {
        $this->record($cafe, FiscalEntry::PAYMENT, $document, 0, ['from' => $from, 'to' => $to]);
    }

    /** Après la clôture Z, le paiement d'un ticket de cette période ne change plus : il s'annule et se refait. */
    public function assertPaymentOpen(Cafe $cafe, string $document): void
    {
        $closed = $this->db->fetchOne("SELECT z.document FROM fiscal_entry s JOIN fiscal_entry z ON z.cafe_id = s.cafe_id AND z.type = 'closing' AND z.seq > s.seq
            WHERE s.cafe_id = :cafe AND s.document = :doc AND s.type = 'sale' ORDER BY z.seq LIMIT 1", ['cafe' => $cafe->getId(), 'doc' => $document]);
        if (false !== $closed) {
            throw new BusinessRuleException([sprintf('Ce ticket est dans la clôture %s : son paiement ne change plus. Annulez-le avec un motif et refaites la vente.', $closed)]);
        }
    }

    /**
     * Clôture Z : totaux de tout ce qui s'est passé depuis la précédente, gravés dans le journal.
     */
    public function close(Cafe $cafe): FiscalEntry
    {
        return $this->em->wrapInTransaction(function () use ($cafe): FiscalEntry {
            $this->em->lock($cafe, LockMode::PESSIMISTIC_WRITE);
            $report = $this->current($cafe);
            if (0 === $report['entries']) {
                throw new BusinessRuleException(['Rien à clôturer : aucune opération depuis la dernière clôture Z.']);
            }
            unset($report['entries']);

            return $this->record($cafe, FiscalEntry::CLOSING, 'Z-'.$report['number'], $report['net'], $report);
        });
    }

    /**
     * Ce que contiendrait la clôture Z maintenant (lecture seule : le « X » des caisses).
     *
     * @return array<string, mixed>
     */
    public function current(Cafe $cafe): array
    {
        /** @var FiscalEntry|null $last */
        $last = $this->em->getRepository(FiscalEntry::class)->findOneBy(['cafe' => $cafe, 'type' => FiscalEntry::CLOSING], ['seq' => 'DESC']);
        $before = $last?->getPayload() ?? [];
        /** @var list<FiscalEntry> $entries */
        $entries = $this->em->createQuery('SELECT e FROM App\Entity\FiscalEntry e WHERE e.cafe = :cafe AND e.seq > :seq ORDER BY e.seq ASC')
            ->setParameters(['cafe' => $cafe, 'seq' => $last?->getSeq() ?? 0])->getResult();

        $r = ['number' => (int) ($before['number'] ?? 0) + 1, 'entries' => \count($entries), 'from' => $last?->getCreatedAt()->format(\DATE_ATOM) ?? ($entries[0] ?? null)?->getCreatedAt()->format(\DATE_ATOM),
            'firstTicket' => null, 'lastTicket' => null, 'sales' => 0, 'salesCount' => 0, 'cancelled' => 0, 'cancelledCount' => 0, 'net' => 0,
            'methods' => [], 'vat' => [], 'sellers' => [], 'repaid' => [], 'paymentChanges' => 0, 'orderChanges' => 0];
        foreach ($entries as $e) {
            $p = $e->getPayload();
            $type = $e->getType();
            if (FiscalEntry::SALE === $type || FiscalEntry::CANCEL === $type) {
                $sign = FiscalEntry::SALE === $type ? 1 : -1;
                if (1 === $sign) {
                    $r['firstTicket'] ??= $e->getDocument();
                    $r['lastTicket'] = $e->getDocument();
                }
                $r[1 === $sign ? 'sales' : 'cancelled'] += abs($e->getAmount());
                ++$r[1 === $sign ? 'salesCount' : 'cancelledCount'];
                $r['net'] += $e->getAmount();
                foreach ($p['payments'] as $method => $amount) {
                    $r['methods'][$method] = ($r['methods'][$method] ?? 0) + $sign * $amount;
                }
                foreach ($p['vat'] as $rate => $ttc) {
                    $r['vat'][$rate] = ($r['vat'][$rate] ?? 0) + $sign * $ttc;
                }
                $r['sellers'][$p['seller']] = ($r['sellers'][$p['seller']] ?? 0) + $e->getAmount();
            } elseif (FiscalEntry::PAYMENT === $type) {
                ++$r['paymentChanges'];
                foreach ([['from', -1], ['to', 1]] as [$side, $sign]) {
                    foreach ($p[$side] as $method => $amount) {
                        $r['methods'][$method] = ($r['methods'][$method] ?? 0) + $sign * $amount;
                    }
                }
            } elseif (FiscalEntry::REPAYMENT === $type) {
                $r['repaid'][$p['method']] = ($r['repaid'][$p['method']] ?? 0) + $e->getAmount();
            } elseif (FiscalEntry::ORDER_CHANGE === $type || FiscalEntry::ORDER_CANCEL === $type) {
                ++$r['orderChanges'];
            }
        }
        ksort($r['vat']);
        $r['methods'] = array_filter($r['methods']);
        $r['vat'] = array_map(static function (int|string $rate, int $ttc): array {
            $base = (int) round($ttc * 100 / (100 + (int) $rate));

            return ['rate' => (int) $rate, 'base' => $base, 'tax' => $ttc - $base];
        }, array_keys($r['vat']), $r['vat']);
        // Total de toutes les clôtures depuis la première : il ne redescend jamais à zéro
        $r['grandTotal'] = (int) ($before['grandTotal'] ?? 0) + $r['net'];

        return $r;
    }

    /**
     * Refait toute la chaîne, et compare les tickets de caisse au journal.
     *
     * @return array{ok: bool, count: int, problems: list<string>, lastHash: ?string}
     */
    public function verify(Cafe $cafe): array
    {
        $previous = str_repeat('0', 64);
        $count = 0;
        $problems = [];
        foreach ($this->db->iterateAssociative('SELECT seq, created_at, business_date, type, document, amount, payload, previous_hash, hash FROM fiscal_entry WHERE cafe_id = :cafe ORDER BY seq', ['cafe' => $cafe->getId()]) as $row) {
            ++$count;
            $hash = FiscalEntry::fingerprint($previous, (int) $cafe->getId(), (int) $row['seq'], $row['created_at'], $row['business_date'], $row['type'], $row['document'], (int) $row['amount'], $row['payload']);
            if ((int) $row['seq'] !== $count) {
                $problems[] = sprintf('Il manque une ligne avant la ligne n° %d.', $row['seq']);
                break;
            }
            if ($row['previous_hash'] !== $previous || $row['hash'] !== $hash) {
                $problems[] = sprintf('La ligne n° %d a été modifiée.', $row['seq']);
                break;
            }
            $previous = $hash;
        }
        $changed = $this->db->fetchFirstColumn("SELECT e.document FROM fiscal_entry e
            LEFT JOIN register_ticket t ON t.cafe_id = e.cafe_id AND e.document = 'C-' || LPAD(t.ticket_number::text, GREATEST(6, LENGTH(t.ticket_number::text)), '0')
            WHERE e.cafe_id = :cafe AND e.type = 'sale' AND e.document LIKE 'C-%'
              AND (t.id IS NULL OR t.total <> e.amount
                OR (t.status = 'cancelled') <> EXISTS (SELECT 1 FROM fiscal_entry c WHERE c.cafe_id = e.cafe_id AND c.document = e.document AND c.type = 'cancel'))
            ORDER BY e.seq LIMIT 10", ['cafe' => $cafe->getId()]);
        foreach ($changed as $document) {
            $problems[] = sprintf('Le ticket %s ne correspond plus au journal.', $document);
        }

        return ['ok' => [] === $problems, 'count' => $count, 'problems' => $problems, 'lastHash' => $count > 0 ? $previous : null];
    }

    /** Empreinte courte de la vente, imprimée sur le ticket */
    public function shortHash(Cafe $cafe, string $document): ?string
    {
        $hash = $this->db->fetchOne("SELECT hash FROM fiscal_entry WHERE cafe_id = :cafe AND document = :doc AND type IN ('sale', 'cancel') ORDER BY seq DESC LIMIT 1", ['cafe' => $cafe->getId(), 'doc' => $document]);

        return false === $hash ? null : strtoupper(substr($hash, 0, 12));
    }

    /** @return array{seller: string, payments: array<string, int>, vat: array<int, int>, lines: list<array<string, mixed>>} */
    private static function tillContent(RegisterTicket $t): array
    {
        $vat = $lines = [];
        foreach ($t->getLines() as $l) {
            $amount = $l['quantity'] * $l['unitPrice'];
            $rate = (int) ($l['vatRate'] ?? 0);
            foreach (\App\Service\Menu\MenuParts::vat($l['parts'] ?? [], $rate, $amount, $l['quantity']) as $r => $a) {
                $vat[$r] = ($vat[$r] ?? 0) + $a;
            }
            $lines[] = ['label' => $l['label'], 'quantity' => $l['quantity'], 'unitPrice' => $l['unitPrice'], 'vatRate' => $rate];
        }

        return ['seller' => $t->getSellerName(), 'payments' => [$t->getPaymentMethod() => $t->getTotal()], 'vat' => $vat, 'lines' => $lines]
            + (null === $t->getReceived() ? [] : ['received' => $t->getReceived()]);
    }

    /** @return array{seller: string, payments: array<string, int>, vat: array<int, int>, lines: list<array<string, mixed>>} */
    private static function tableContent(TableOrder $o): array
    {
        $vat = $lines = [];
        foreach ($o->getLines() as $l) {
            foreach ($l->getVatAmounts() as $rate => $amount) {
                $vat[$rate] = ($vat[$rate] ?? 0) + $amount;
            }
            $lines[] = ['label' => $l->getLabel(), 'detail' => $l->getDetail(), 'quantity' => $l->getQuantity(), 'unitPrice' => $l->getUnitPrice(), 'vatRate' => $l->getVatRate()]
                + ($l->getDiscount() > 0 ? ['discount' => $l->getDiscount()] : []);
        }

        return ['seller' => ($o->getTakenBy() ?? $o->getValidatedBy())?->getDisplayName() ?? 'Tables', 'table' => $o->getTableName(), 'payments' => self::payments($o), 'vat' => $vat, 'lines' => $lines];
    }

    /** @return array<string, int> parts de la commande par moyen ; facturée au partenaire : « partner » */
    public static function payments(TableOrder $o): array
    {
        return $o->isPartnerBilled() ? ['partner' => $o->getNet()] : $o->amountsByMethod();
    }

    /** La vente d'une commande est faite dès qu'elle est réglée ou servie */
    public static function isSold(TableOrder $o): bool
    {
        return null !== $o->getPaidAt() || OrderStatus::Served === $o->getStatus();
    }
}
