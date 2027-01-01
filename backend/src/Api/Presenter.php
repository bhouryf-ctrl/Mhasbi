<?php

namespace App\Api;

use App\Entity\Article;
use App\Entity\CashClosure;
use App\Entity\Expense;
use App\Entity\ExpenseCategory;
use App\Entity\RecurringExpense;
use App\Entity\Invoice;
use App\Entity\Product;
use App\Entity\StockMovement;
use App\Entity\Supplier;
use App\Entity\OrderLine;
use App\Entity\TableOrder;
use App\Enum\OrderStatus;
use App\Service\Menu\ArticleOptions;
use App\Service\Document\DocumentChecker;
use App\Service\Stock\StockDisplay;
use App\Service\Stock\StockValuator;

/**
 * Représentation JSON des entités pour l'application mobile.
 * Montants en millimes, quantités en unité de base.
 */
final class Presenter
{
    public function __construct(
        private readonly StockValuator $valuator,
        private readonly StockDisplay $display,
        private readonly DocumentChecker $checker,
        private readonly \Doctrine\ORM\EntityManagerInterface $em,
        private readonly \App\Service\Document\TicketCheck $checks,
        private readonly \App\Service\Room\TableServers $tableServers,
    ) {
    }

    /** @return array<string, mixed> */
    public function product(Product $p): array
    {
        return [
            'id' => $p->getId(),
            'name' => $p->getName(),
            'unit' => $p->getUnit()->value,
            'quantity' => $p->getQuantity(),
            'display' => $this->display->describe($p),
            'value' => $this->valuator->stockValue($p, $p->getCafe()->getValuationMethod()),
            'minThreshold' => $p->getMinThreshold(),
            'belowThreshold' => $p->isBelowThreshold(),
            'containerSize' => $p->getContainerSize(),
            'shiftCheck' => $p->isShiftCheck(),
            'supplierId' => $p->getSupplier()?->getId(),
        ];
    }

    /** @return array<string, mixed> */
    public function supplier(Supplier $s): array
    {
        return ['id' => $s->getId(), 'name' => $s->getName(), 'taxId' => $s->getTaxId(), 'phone' => $s->getPhone()];
    }

    /** @return array<string, mixed> */
    public function article(Article $a): array
    {
        $recipe = [];
        foreach ($a->getRecipe() as $line) {
            $recipe[] = [
                'productId' => $line->getProduct()->getId(),
                'product' => $line->getProduct()->getName(),
                'unit' => $line->getProduct()->getUnit()->value,
                'quantity' => $line->getQuantity(),
            ];
        }

        return [
            'id' => $a->getId(),
            'name' => $a->getName(),
            'shortName' => $a->getShortName(),
            'description' => $a->getDescription(),
            'category' => $a->getCategory(),
            'salePrice' => $a->getSalePrice(),
            'vatRate' => $a->getVatRate(),
            'visibleOnMenu' => $a->isVisibleOnMenu(),
            'soldByWeight' => $a->isSoldByWeight(),
            'position' => $a->getPosition(),
            'hasPhoto' => null !== $a->getPhoto(),
            'recipe' => $recipe,
            'options' => $a->getOptions(),
            'station' => $a->getStation(),
            // Poste d'après la catégorie, quand rien n'est choisi
            'defaultStation' => ArticleOptions::station($a),
        ];
    }

    /** @return array<string, mixed> */
    public function invoice(Invoice $i): array
    {
        $lines = [];
        foreach ($i->getLines() as $line) {
            $lines[] = [
                'designation' => $line->getDesignation(),
                'quantity' => $line->getQuantity(),
                'unit' => $line->getUnit(),
                'unitPrice' => $line->getUnitPrice(),
                'total' => $line->getTotal(),
                'productId' => $line->getProduct()?->getId(),
                'product' => $line->getProduct()?->getName(),
                'conversion' => $line->getConversion(),
                'baseQuantity' => $line->getBaseQuantity(),
                'tracked' => $line->isTracked(),
                'vatRate' => $line->getVatRate(),
                'confidence' => $line->getConfidence(),
            ];
        }

        return [
            'id' => $i->getId(),
            'status' => $i->getStatus()->value,
            'kind' => $i->getKind()->value,
            'category' => $i->getCategory() ? $this->category($i->getCategory()) : null,
            'dueDate' => $i->getDueDate()?->format('Y-m-d'),
            // Sans échéance écrite : 30 jours après la date de facture, comme dans l'échéancier
            'dueOn' => $i->getDueOn()?->format('Y-m-d'),
            'overdue' => $i->isOverdue(),
            'paidOn' => $i->getPaidOn()?->format('Y-m-d'),
            'paymentMethod' => $i->getPaymentMethod()?->value,
            'paidAmount' => $i->getPaidAmount(),
            'remaining' => $i->getRemaining(),
            'payments' => array_values($i->getPayments()->map(static fn (\App\Entity\InvoicePayment $p) => [
                'id' => $p->getId(), 'amount' => $p->getAmount(), 'paidOn' => $p->getPaidOn()->format('Y-m-d'), 'method' => $p->getMethod()->value, 'fromDrawer' => $p->isFromDrawer(),
            ])->toArray()),
            'supplier' => $i->getSupplier() ? $this->supplier($i->getSupplier()) : null,
            'readSupplierName' => $i->getReadSupplierName(),
            'number' => $i->getNumber(),
            'issuedOn' => $i->getIssuedOn()?->format('Y-m-d'),
            'totalExclTax' => $i->getTotalExclTax(),
            'totalTax' => $i->getTotalTax(),
            'stampDuty' => $i->getStampDuty(),
            'totalInclTax' => $i->getTotalInclTax(),
            'pageCount' => \count($i->getPages()),
            'readingError' => $i->getReadingError(),
            'lines' => $lines,
            'issues' => $i->isValidated() ? [] : $this->checker->checkInvoice($i),
            'warnings' => $i->isValidated() ? [] : $this->checker->invoiceWarnings($i),
            'createdAt' => $i->getCreatedAt()->format(\DATE_ATOM),
            'validatedAt' => $i->getValidatedAt()?->format(\DATE_ATOM),
        ];
    }

    /** @return array<string, mixed> */
    public function closure(CashClosure $c): array
    {
        $check = $c->isCheck() ? $this->checks->compare($c) : null;
        if (null !== $check) {
            $c = $this->checks->view($c); // ce que dit le ticket, alors que la vente reste au comptage
        }
        $lines = [];
        foreach ($c->getLines() as $line) {
            $lines[] = [
                'label' => $line->getLabel(),
                'quantity' => $line->getQuantity(),
                'amount' => $line->getAmount(),
                'articleId' => $line->getArticle()?->getId(),
                'article' => $line->getArticle()?->getName(),
                'confidence' => $line->getConfidence(),
            ];
        }

        return [
            'id' => $c->getId(),
            'status' => $c->getStatus()->value,
            'register' => $c->getRegister(),
            'businessDate' => $c->getBusinessDate()?->format('Y-m-d'),
            'totalCollected' => $c->getTotalCollected(),
            'cashAmount' => $c->getCashAmount(),
            'openAmount' => $c->getOpenAmount(),
            'sharedCash' => $c->getSharedCash(),
            'cardAmount' => $c->getCardAmount(),
            'covers' => $c->getCovers(),
            'averageTicket' => $c->getAverageTicket(),
            'creditAmount' => $c->getCreditAmount(),
            'openingFloat' => $c->getOpeningFloat(),
            'drawerOuts' => $c->getDrawerOuts(),
            'dayOuts' => $c->getDayOuts(),
            'countedCash' => $c->getCountedCash(),
            'countedBy' => $c->getCountedBy()?->getDisplayName(),
            'countedWith' => $c->getCountedWith()?->getRegister(),
            'expectedCash' => $c->getExpectedCash(),
            'cashGap' => $c->getCashGap(),
            'partnerDiscount' => $c->getPartnerDiscount(),
            'partnerDeduction' => $c->getPartnerDeduction(),
            'netCollected' => $c->getNetCollected(),
            'pageCount' => \count($c->getPages()),
            'readingError' => $c->getReadingError(),
            'ticketNumber' => $c->getTicketNumber(),
            'ticketDate' => $c->getTicketDate()?->format('Y-m-d'),
            'totalOnly' => $c->isTotalOnly(),
            'ticket' => $c->isTicket() || $c->isCheck(),
            'check' => $check,
            'machine' => \App\Service\Coffee\CoffeeMachine::view($c),
            'lines' => $lines,
            'paymentChanges' => null === $c->getId() ? [] : $this->paymentChanges($c),
            'issues' => $c->isValidated() ? [] : $this->checker->checkClosure($c),
            'createdAt' => $c->getCreatedAt()->format(\DATE_ATOM),
            'validatedAt' => $c->getValidatedAt()?->format(\DATE_ATOM),
        ];
    }

    /**
     * Changements de moyen de paiement faits après la vente sur les tickets et commandes de cette vente,
     * montrés au gérant quand il compte le tiroir (« espèces → carte » fait sortir de l'argent attendu).
     *
     * @return list<array{kind: string, number: ?int, total: int, changes: list<string>, cashToOther: bool}>
     */
    private function paymentChanges(CashClosure $c): array
    {
        $cash = \App\Entity\RegisterTicket::LABELS['cash'] ?? 'Espèces';
        $out = [];
        foreach ([[\App\Entity\RegisterTicket::class, 'ticket'], [\App\Entity\TableOrder::class, 'table']] as [$class, $kind]) {
            $rows = $this->em->createQuery('SELECT x FROM '.$class.' x WHERE x.closure = :c AND x.paymentChange IS NOT NULL')->setParameter('c', $c)->getResult();
            foreach ($rows as $x) {
                $changes = $x->getPaymentChanges();
                $out[] = [
                    'kind' => $kind,
                    'number' => $x->getTicketNumber(),
                    'total' => (int) $x->getTotal(),
                    'changes' => $changes,
                    'cashToOther' => [] !== array_filter($changes, static fn (string $l) => str_starts_with($l, $cash.' →')),
                ];
            }
        }

        return $out;
    }

    /** @return array<string, mixed> */
    public function movement(StockMovement $m): array
    {
        return [
            'id' => $m->getId(),
            'type' => $m->getType()->value,
            'quantity' => $m->getQuantity(),
            'value' => $m->getValue(),
            'date' => $m->getOccurredOn()->format('Y-m-d'),
            'reason' => $m->getReason(),
            'invoiceId' => $m->getInvoice()?->getId(),
            'closureId' => $m->getClosure()?->getId(),
            'cancelled' => $m->isCancelled(),
            'reversal' => null !== $m->getReversalOf(),
        ];
    }

    /** @return array<string, mixed> */
    public function category(ExpenseCategory $c): array
    {
        return [
            'id' => $c->getId(),
            'name' => $c->getName(),
            'accountCode' => $c->getAccountCode(),
            'operatingExpense' => $c->isOperatingExpense(),
            'goods' => ExpenseCategory::GOODS === $c->getSystemKey(),
            'withholdingRate' => $c->getWithholdingRate(),
        ];
    }

    /** @return array<string, mixed> */
    public function expense(Expense $e): array
    {
        return [
            'id' => $e->getId(),
            'label' => $e->getLabel(),
            'category' => $this->category($e->getCategory()),
            'date' => $e->getIncurredOn()->format('Y-m-d'),
            'amountExclTax' => $e->getAmountExclTax(),
            'vat' => $e->getVat(),
            'amountInclTax' => $e->getAmountInclTax(),
            'withholding' => $e->getWithholding(),
            'withholdingRate' => $e->getWithholdingRate(),
            'amountPaid' => $e->getAmountPaid(),
            'supplierName' => $e->getSupplierName(),
            'supplierTaxId' => $e->getSupplierTaxId(),
            'hasReceipt' => null !== $e->getReceipt(),
            'deductibleVat' => $e->getDeductibleVat(),
            'dueDate' => $e->getDueDate()?->format('Y-m-d'),
            'paidOn' => $e->getPaidOn()?->format('Y-m-d'),
            'paymentMethod' => $e->getPaymentMethod()?->value,
            'recurringId' => $e->getRecurring()?->getId(),
        ];
    }

    /** @return array<string, mixed> */
    public function recurring(RecurringExpense $r): array
    {
        return [
            'id' => $r->getId(),
            'label' => $r->getLabel(),
            'category' => $this->category($r->getCategory()),
            'amountExclTax' => $r->getAmountExclTax(),
            'vat' => $r->getVat(),
            'dayOfMonth' => $r->getDayOfMonth(),
            'paymentMethod' => $r->getPaymentMethod()?->value,
            'paidAutomatically' => $r->isPaidAutomatically(),
            'startsOn' => $r->getStartsOn()->format('Y-m-d'),
            'active' => $r->isActive(),
        ];
    }
    /** @return array<string, mixed> commande express, pour l'écran Commandes */
    public function order(TableOrder $o): array
    {
        $lines = [];
        foreach ($o->getLines() as $line) {
            $lines[] = [
                'id' => $line->getId(),
                'articleId' => $line->getArticle()?->getId(),
                'label' => $line->getLabel(),
                'quantity' => $line->getQuantity(),
                'unitPrice' => $line->getUnitPrice(),
                'offerable' => $line->getUnitPrice() > 0 && \App\Service\Loyalty\Loyalty::canOffer($line->getArticle(), $line->getParts()),
                'amount' => $line->getAmount(),
                'grams' => $line->getGrams(),
                'options' => $line->getOptions(),
                'note' => $line->getNote(),
                'detail' => $line->getDetail(),
                'station' => $line->getStations()[0] ?? ArticleOptions::NONE,
                'ready' => null !== $line->getReadyAt(),
            ];
        }

        return [
            'id' => $o->getId(),
            'clientRef' => $o->getClientRef(),
            'status' => $o->getStatus()->value,
            'statusLabel' => $o->getStatus()->label(),
            'tableId' => $o->getDiningTable()?->getId(),
            'table' => $o->getTableName(),
            ...$this->away($o),
            'note' => $o->getNote(),
            'lines' => $lines,
            'subtotal' => $o->getTotal(),
            'discount' => $o->getDiscount(),
            'partnerBilled' => $o->isPartnerBilled(),
            'total' => $o->getNet(),
            'due' => $o->getDue(),
            'createdAt' => $o->getCreatedAt()->format(\DATE_ATOM),
            'ticketNumber' => $o->getTicketNumber(),
            'validatedAt' => $o->getValidatedAt()?->format(\DATE_ATOM),
            'validatedBy' => $o->getValidatedBy()?->getDisplayName(),
            'servedAt' => $o->getServedAt()?->format(\DATE_ATOM),
            'closedAt' => $o->getClosedAt()?->format(\DATE_ATOM),
            'closedBy' => $o->getClosedBy()?->getDisplayName(),
            'reason' => $o->getReason(),
            'adjustments' => $o->getAdjustments(),
            'paymentMethod' => null === $o->getTicketNumber() ? null : $o->getPaymentMethod(),
            'paymentChange' => $o->getPaymentChange(),
            'paymentChanges' => $o->getPaymentChanges(),
            'paid' => null !== $o->getPaidAt(),
            'payments' => $o->getPayments(),
            'takenBy' => $o->getTakenBy()?->getDisplayName(),
            'server' => \App\Enum\OrderStatus::Pending === $o->getStatus() && null !== $o->getDiningTable() ? $this->tableServers->at($o->getDiningTable())?->getName() : $o->getServerName(),
            'sitting' => $o->getSitting(),
            'guests' => $o->getGuests(),
            'ticket' => null === $o->getTicketNumber() ? null : $this->ticket($o),
        ];
    }

    /** @return array<string, ?string> commande à emporter ou à livrer : le client, l'heure demandée, le livreur */
    private function away(TableOrder $o): array
    {
        return [
            'away' => $o->getAway(),
            'customer' => $o->getCustomerName(),
            'phone' => $o->getCustomerPhone(),
            'address' => $o->getAddress(),
            'wantedAt' => $o->getWantedAt()?->format(\DATE_ATOM),
            'departedAt' => $o->getDepartedAt()?->format(\DATE_ATOM),
            'courier' => $o->getCourier(),
        ];
    }

    /**
     * Bon de préparation d'un poste (cuisine ou bar ; null : les deux) : sans prix.
     *
     * @return array<string, mixed>
     */
    public function kitchenOrder(TableOrder $o, ?string $station): array
    {
        $lines = [];
        $show = static fn (OrderLine $line, ?string $station) => ['id' => $line->getId(), 'label' => $line->getLabel(), 'quantity' => $line->getQuantity(), 'detail' => $line->getDetailFor($station),
            'station' => $station ?? $line->getStations()[0], 'ready' => $line->isReadyFor($station)];
        foreach ($o->getLines() as $line) {
            if ($line->concerns($station)) {
                // Menu préparé à plusieurs postes : ce que chacun prépare, pour l'écran qui les montre tous
                $lines[] = $show($line, $station) + (null === $station && \count($line->getStations()) > 1 ? ['places' => array_map(static fn (string $s) => $show($line, $s), $line->getStations())] : []);
            }
        }

        return [
            'id' => $o->getId(),
            'ticketNumber' => $o->getTicketNumber(),
            'table' => $o->getTableName(),
            ...$this->away($o),
            'note' => $o->getNote(),
            'takenBy' => $o->getTakenBy()?->getDisplayName(),
            'validatedAt' => $o->getValidatedAt()?->format(\DATE_ATOM),
            'paid' => null !== $o->getPaidAt(),
            'lines' => $lines,
            'changes' => $o->getAdjustments(),
        ];
    }

    /**
     * Ticket de la commande : montants TTC, TVA par taux (prix TTC de la carte, TVA comprise).
     * Ticket non fiscal tant que Mhasbi n'est relié à aucune caisse homologuée.
     *
     * @return array<string, mixed>
     */
    public function ticket(TableOrder $o): array
    {
        $byRate = [];
        foreach ($o->getLines() as $line) {
            foreach ($line->getVatAmounts() as $rate => $amount) {
                $byRate[$rate] = ($byRate[$rate] ?? 0) + $amount;
            }
        }
        ksort($byRate);
        $vat = [];
        foreach ($byRate as $rate => $ttc) {
            $ht = (int) round($ttc * 100 / (100 + $rate));
            $vat[] = ['rate' => $rate, 'base' => $ht, 'tax' => $ttc - $ht, 'total' => $ttc];
        }
        $cafe = $o->getCafe();

        return [
            'number' => sprintf('%06d', (int) $o->getTicketNumber()),
            'cancelled' => OrderStatus::Cancelled === $o->getStatus(),
            'fiscal' => false,
            'mention' => 'Ticket non fiscal – bon de commande',
            'cafe' => $cafe->getName(),
            'taxId' => $cafe->getTaxId(),
            'table' => $o->getTableName(),
            'issuedAt' => $o->getValidatedAt()?->format(\DATE_ATOM),
            'cancelledAt' => OrderStatus::Cancelled === $o->getStatus() ? $o->getClosedAt()?->format(\DATE_ATOM) : null,
            'vat' => $vat,
            'discount' => $o->getDiscount(),
            'total' => $o->getNet(),
        ];
    }
}
