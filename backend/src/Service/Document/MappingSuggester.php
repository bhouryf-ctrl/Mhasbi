<?php

namespace App\Service\Document;

use App\Entity\CashClosure;
use App\Entity\Invoice;
use App\Repository\ArticleAliasRepository;
use App\Repository\ArticleRepository;
use App\Repository\SupplierMappingRepository;

/**
 * Applique les correspondances apprises aux lignes qui n'en ont pas encore :
 * désignation fournisseur → produit, libellé de caisse → article.
 */
final class MappingSuggester
{
    public function __construct(
        private readonly SupplierMappingRepository $supplierMappings,
        private readonly ArticleAliasRepository $aliases,
        private readonly ArticleRepository $articles,
    ) {
    }

    public function suggestForInvoice(Invoice $invoice): void
    {
        $supplier = $invoice->getSupplier();
        if (null === $supplier) {
            return;
        }
        foreach ($invoice->getLines() as $line) {
            if (null !== $line->getProduct() || !$line->isTracked()) {
                continue;
            }
            $mapping = $this->supplierMappings->findFor($supplier, $line->getDesignation());
            if (null !== $mapping) {
                $line->mapTo($mapping->getProduct(), $mapping->getConversion());
            }
        }
    }

    public function suggestForClosure(CashClosure $closure): void
    {
        foreach ($closure->getLines() as $line) {
            if (null !== $line->getArticle()) {
                continue;
            }
            $article = $this->aliases->findFor($closure->getCafe(), $line->getLabel())?->getArticle()
                ?? $this->articles->findByLabel($closure->getCafe(), $line->getLabel());
            $line->setArticle($article);
        }
    }
}
