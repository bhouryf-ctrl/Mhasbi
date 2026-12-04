<?php

namespace App\Api;

use App\Entity\Article;
use App\Entity\CashClosure;
use App\Entity\Invoice;
use App\Entity\Product;
use App\Entity\StockMovement;
use App\Entity\Supplier;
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
        ];
    }

    /** @return array<string, mixed> */
    public function supplier(Supplier $s): array
    {
        return ['id' => $s->getId(), 'name' => $s->getName(), 'taxId' => $s->getTaxId()];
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
            'description' => $a->getDescription(),
            'category' => $a->getCategory(),
            'salePrice' => $a->getSalePrice(),
            'vatRate' => $a->getVatRate(),
            'visibleOnMenu' => $a->isVisibleOnMenu(),
            'position' => $a->getPosition(),
            'recipe' => $recipe,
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
                'confidence' => $line->getConfidence(),
            ];
        }

        return [
            'id' => $i->getId(),
            'status' => $i->getStatus()->value,
            'supplier' => $i->getSupplier() ? $this->supplier($i->getSupplier()) : null,
            'readSupplierName' => $i->getReadSupplierName(),
            'number' => $i->getNumber(),
            'issuedOn' => $i->getIssuedOn()?->format('Y-m-d'),
            'totalExclTax' => $i->getTotalExclTax(),
            'totalTax' => $i->getTotalTax(),
            'stampDuty' => $i->getStampDuty(),
            'totalInclTax' => $i->getTotalInclTax(),
            'pageCount' => \count($i->getPages()),
            'lines' => $lines,
            'issues' => $i->isValidated() ? [] : $this->checker->checkInvoice($i),
            'createdAt' => $i->getCreatedAt()->format(\DATE_ATOM),
            'validatedAt' => $i->getValidatedAt()?->format(\DATE_ATOM),
        ];
    }

    /** @return array<string, mixed> */
    public function closure(CashClosure $c): array
    {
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
            'cardAmount' => $c->getCardAmount(),
            'pageCount' => \count($c->getPages()),
            'lines' => $lines,
            'issues' => $c->isValidated() ? [] : $this->checker->checkClosure($c),
            'createdAt' => $c->getCreatedAt()->format(\DATE_ATOM),
            'validatedAt' => $c->getValidatedAt()?->format(\DATE_ATOM),
        ];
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
        ];
    }
}
