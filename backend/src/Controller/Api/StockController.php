<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\Product;
use App\Enum\DocumentStatus;
use App\Exception\BusinessRuleException;
use App\Repository\CashClosureRepository;
use App\Repository\InvoiceRepository;
use App\Repository\ProductRepository;
use App\Repository\StockMovementRepository;
use App\Service\Stock\StockLedger;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\Routing\Attribute\Route;

/**
 * Stock, pertes, inventaire et alertes.
 */
#[Route('/api')]
final class StockController extends ApiController
{
    #[Route('/stock', methods: ['GET'])]
    public function stock(ProductRepository $products): JsonResponse
    {
        $items = array_map($this->presenter->product(...), $products->forCafe($this->cafe()));

        return $this->json([
            'valuationMethod' => $this->cafe()->getValuationMethod()->value,
            'totalValue' => array_sum(array_column($items, 'value')),
            'products' => $items,
        ]);
    }

    #[Route('/stock/{id}/movements', methods: ['GET'], requirements: ['id' => '\d+'])]
    public function movements(int $id, StockMovementRepository $movements): JsonResponse
    {
        $product = $this->own(Product::class, $id);

        return $this->json([
            'product' => $this->presenter->product($product),
            'movements' => array_map(
                $this->presenter->movement(...),
                $movements->findBy(['product' => $product], ['occurredOn' => 'DESC', 'id' => 'DESC'], 200),
            ),
        ]);
    }

    /** Déclare une perte ou une casse : { quantity, reason, date? } */
    #[Route('/stock/{id}/losses', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function loss(int $id, Request $request, StockLedger $ledger): JsonResponse
    {
        $product = $this->own(Product::class, $id);
        $in = Payload::fromRequest($request);
        $quantity = (int) $in->int('quantity');
        if ($quantity <= 0) {
            throw new BusinessRuleException(['La quantité perdue doit être positive.']);
        }
        $movement = $ledger->loss($product, $quantity, $in->date('date') ?? new \DateTimeImmutable('today'), $in->requiredString('reason'));
        $this->em->flush();

        return $this->json($this->presenter->movement($movement), 201);
    }

    /**
     * Inventaire : { date?, counts: [{ productId, counted }] }.
     * Ajuste le stock aux quantités comptées et renvoie les écarts, en quantité et en millimes.
     */
    #[Route('/inventory', methods: ['POST'])]
    public function inventory(Request $request, StockLedger $ledger): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $date = $in->date('date') ?? new \DateTimeImmutable('today');
        $gaps = [];

        $this->em->wrapInTransaction(function () use ($in, $ledger, $date, &$gaps): void {
            foreach ($in->list('counts') as $count) {
                $product = $this->own(Product::class, $count->int('productId'));
                $counted = (int) $count->int('counted');
                if ($counted < 0) {
                    throw new BusinessRuleException([sprintf('« %s » : la quantité comptée ne peut pas être négative.', $product->getName())]);
                }
                $theoretical = $product->getQuantity();
                $movement = $ledger->adjustTo($product, $counted, $date);
                $gaps[] = [
                    'productId' => $product->getId(),
                    'product' => $product->getName(),
                    'unit' => $product->getUnit()->value,
                    'theoretical' => $theoretical,
                    'counted' => $counted,
                    'gap' => $counted - $theoretical,
                    'value' => $movement?->getValue() ?? 0,
                ];
            }
        });

        return $this->json([
            'date' => $date->format('Y-m-d'),
            'totalGapValue' => array_sum(array_column($gaps, 'value')),
            'gaps' => $gaps,
        ]);
    }

    /** Alertes : produits sous le seuil, documents en attente de validation, paiements à faire. */
    #[Route('/alerts', methods: ['GET'])]
    public function alerts(ProductRepository $products, InvoiceRepository $invoices, CashClosureRepository $closures, \App\Service\Treasury\TreasuryService $treasury): JsonResponse
    {
        $cafe = $this->cafe();
        // Échéances dans les 3 jours ou en retard
        $due = $treasury->schedule($cafe, new \DateTimeImmutable('today'), 3);

        return $this->json([
            'lowStock' => array_map($this->presenter->product(...), $products->belowThreshold($cafe)),
            'invoicesToVerify' => \count($invoices->forCafe($cafe, DocumentStatus::ToVerify, 500)),
            'closuresToVerify' => \count($closures->forCafe($cafe, DocumentStatus::ToVerify, 500)),
            'paymentsDue' => $due,
        ]);
    }
}
