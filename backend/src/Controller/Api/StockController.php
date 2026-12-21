<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\InvoiceLine;
use App\Entity\PlanningRules;
use App\Entity\Product;
use App\Entity\StockCount;
use App\Enum\DocumentStatus;
use App\Enum\MovementType;
use App\Exception\BusinessRuleException;
use App\Repository\CashClosureRepository;
use App\Repository\InvoiceRepository;
use App\Repository\ProductRepository;
use App\Repository\StockMovementRepository;
use App\Service\Stock\StockLedger;
use Doctrine\DBAL\LockMode;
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

        // Repères en lecture seule pour l'en-tête de l'écran : pertes du mois et dernier inventaire
        $month = new \DateTimeImmutable('first day of this month');
        $q = $this->em->createQueryBuilder()->from(\App\Entity\StockMovement::class, 'm')->join('m.product', 'p')
            ->where('p.cafe = :cafe AND m.type = :type')->setParameter('cafe', $this->cafe());
        $losses = (int) (clone $q)->select('COALESCE(SUM(ABS(m.value)), 0)')->andWhere('m.occurredOn >= :from')
            ->setParameter('type', MovementType::Loss)->setParameter('from', $month)->getQuery()->getSingleScalarResult();
        $last = (clone $q)->select('MAX(m.occurredOn)')->setParameter('type', MovementType::Inventory)->getQuery()->getSingleScalarResult();

        return $this->json([
            'valuationMethod' => $this->cafe()->getValuationMethod()->value,
            'totalValue' => array_sum(array_column($items, 'value')),
            'monthLosses' => $losses,
            'lastInventory' => null === $last ? null : substr((string) $last, 0, 10),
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
        $quantity = (int) $in->positiveInt('quantity');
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
                $counted = (int) $count->positiveInt('counted');
                if ($counted < 0) {
                    throw new BusinessRuleException([sprintf('« %s » : la quantité comptée ne peut pas être négative.', $product->getName())]);
                }
                $theoretical = $product->getQuantity();
                // Comptage gardé tel quel pour le contrôle anti-fuite (même sans écart)
                $this->em->persist(new StockCount($product, $date, null, $counted, $theoretical));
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

    /** Services de la journée proposés à la passation (sans dépendre du planning, qui peut être fermé). */
    #[Route('/handover', methods: ['GET'])]
    public function handoverServices(): JsonResponse
    {
        $this->assertHandover();
        $rules = $this->em->getRepository(PlanningRules::class)->findOneBy(['cafe' => $this->cafe()]) ?? new PlanningRules($this->cafe());
        $products = $this->em->getRepository(Product::class)->findBy(['cafe' => $this->cafe(), 'shiftCheck' => true], ['name' => 'ASC']);

        return $this->json([
            'services' => array_map(static fn (array $s) => ['label' => $s['label'], 'start' => $s['start'], 'end' => $s['end']], $rules->getShifts()),
            // Produits à compter, sans le restant attendu : on compte ce qu'on voit, sans être influencé
            'products' => array_map(static fn (Product $p) => ['id' => $p->getId(), 'name' => $p->getName(), 'unit' => $p->getUnit()->value, 'shiftCheck' => true, 'display' => ''], $products),
        ]);
    }

    private function assertHandover(): void
    {
        $user = $this->getUser();
        if (!$user instanceof \App\Entity\User || !$this->cafe()->allowsHandover($user)) {
            throw $this->createAccessDeniedException('Fin de service réservée au gérant.');
        }
    }

    /**
     * Passation de fin de service pour les produits suivis à chaque service (verres, chicha…) :
     * { date?, service: « Matin »…, counts: [{ productId, remaining, broken? }] }.
     * La casse est enregistrée en perte, puis le stock est ajusté au restant compté ;
     * l'écart (restant compté – restant attendu après casse) est renvoyé pour chaque produit.
     */
    #[Route('/handover', methods: ['POST'])]
    public function handover(Request $request, StockLedger $ledger, \App\Service\Leak\LeakAnalyzer $leaks): JsonResponse
    {
        $this->assertHandover();
        $in = Payload::fromRequest($request);
        $date = $in->date('date') ?? new \DateTimeImmutable('today');
        $service = $in->string('service', null, 30) ?: 'Service';
        $rows = [];
        $this->em->wrapInTransaction(function () use ($in, $ledger, $date, $service, &$rows): void {
            // Verrou sur l'établissement : deux envois simultanés passent l'un après l'autre, le second est refusé
            $this->em->lock($this->cafe(), LockMode::PESSIMISTIC_WRITE);
            // Un double envoi (double appui sur un téléphone lent) compterait la casse deux fois
            $already = (int) $this->em->createQuery(
                'SELECT COUNT(m.id) FROM App\Entity\StockMovement m WHERE m.cafe = :cafe AND m.occurredOn = :date AND LOWER(m.reason) IN (:reasons)'
            )
                ->setParameter('cafe', $this->cafe())
                ->setParameter('date', $date, 'date_immutable')
                ->setParameter('reasons', [mb_strtolower("Casse · $service"), mb_strtolower("Passation · $service")])
                ->getSingleScalarResult();
            if ($already > 0) {
                throw new BusinessRuleException([sprintf('La passation du service « %s » est déjà enregistrée pour le %s.', $service, $date->format('d/m/Y'))]);
            }

            foreach ($in->list('counts') as $count) {
                $product = $this->own(Product::class, $count->int('productId'));
                $remaining = $count->positiveInt('remaining');
                $broken = (int) $count->positiveInt('broken', 0);
                if (null === $remaining) {
                    continue;
                }
                if ($remaining < 0 || $broken < 0) {
                    throw new BusinessRuleException([sprintf('« %s » : les quantités ne peuvent pas être négatives.', $product->getName())]);
                }
                $before = $product->getQuantity();
                $lossValue = 0;
                if ($broken > 0) {
                    $lossValue = $ledger->loss($product, $broken, $date, "Casse · $service")->getValue();
                }
                $expected = $product->getQuantity();
                $this->em->persist(new StockCount($product, $date, $service, $remaining, $expected));
                $movement = $ledger->adjustTo($product, $remaining, $date, "Passation · $service");
                $rows[] = [
                    'productId' => $product->getId(),
                    'product' => $product->getName(),
                    'unit' => $product->getUnit()->value,
                    'before' => $before,
                    'broken' => $broken,
                    'brokenValue' => -$lossValue,
                    'expected' => $expected,
                    'remaining' => $remaining,
                    'gap' => $remaining - $expected,
                    'gapValue' => $movement?->getValue() ?? 0,
                ];
            }
        });
        if ([] === $rows) {
            throw new BusinessRuleException(['Indiquez le restant d\'au moins un produit.']);
        }
        // Contrôle anti-fuite : écart du service comparé à ce que les ventes auraient dû consommer
        if ($this->cafe()->hasFeature(\App\Enum\Feature::LeakControl)) {
            $periods = [];
            foreach ($leaks->analyze($this->cafe(), $date, $date)['rows'] as $r) {
                if (mb_strtolower((string) $r['service']) === mb_strtolower($service)) {
                    $periods[$r['product']] = $r;
                }
            }
            foreach ($rows as &$row) {
                $r = $periods[$row['productId']] ?? null;
                $row['leak'] = null === $r ? null : ['status' => $r['status'], 'expected' => $r['expected'], 'real' => $r['real'], 'gap' => $r['gap'], 'gapPct' => $r['gapPct'], 'gapValue' => $r['gapValue'], 'incomplete' => $r['incomplete']];
            }
            unset($row);
        }

        return $this->json([
            'date' => $date->format('Y-m-d'),
            'service' => $service,
            'brokenValue' => array_sum(array_column($rows, 'brokenValue')),
            'gapValue' => array_sum(array_column($rows, 'gapValue')),
            'rows' => $rows,
        ]);
    }

    /** Alertes : produits sous le seuil, documents en attente de validation, paiements à faire. */
    /**
     * Bon de commande proposé : produits sous le seuil, regroupés par leur dernier fournisseur,
     * avec la quantité qui ramène le stock au double du seuil, en unités du fournisseur
     * (cartons, bouteilles…) quand une facture l'a déjà appris.
     */
    #[Route('/purchase-order', methods: ['GET'])]
    public function purchaseOrder(ProductRepository $products): JsonResponse
    {
        $groups = [];
        foreach ($products->belowThreshold($this->cafe()) as $product) {
            /** @var InvoiceLine|null $last */
            $last = $this->em->createQueryBuilder()
                ->select('l')->from(InvoiceLine::class, 'l')->join('l.invoice', 'i')
                ->where('l.product = :product')->andWhere('i.status = :validated')
                ->setParameter('product', $product)->setParameter('validated', DocumentStatus::Validated)
                ->orderBy('i.issuedOn', 'DESC')->addOrderBy('l.id', 'DESC')
                ->setMaxResults(1)->getQuery()->getOneOrNullResult();
            $missing = max(2 * $product->getMinThreshold() - $product->getQuantity(), 1);
            $conversion = $last?->getConversion();
            $supplier = $last?->getInvoice()->getSupplier();
            $key = $supplier?->getId() ?? 0;
            $groups[$key] ??= ['supplier' => null === $supplier ? null : ['id' => $supplier->getId(), 'name' => $supplier->getName()], 'lines' => []];
            $groups[$key]['lines'][] = [
                'productId' => $product->getId(),
                'product' => $product->getName(),
                'unit' => $product->getUnit()->value,
                'inStock' => $product->getQuantity(),
                'minThreshold' => $product->getMinThreshold(),
                // Ce que le fournisseur écrit sur sa facture, et combien d'unités de base cela fait
                'designation' => $last?->getDesignation(),
                'conversion' => $conversion,
                'unitPrice' => $last?->getUnitPrice(),
                'suggested' => null !== $conversion && $conversion > 0 ? (int) ceil($missing / $conversion) : $missing,
            ];
        }
        // Les produits sans fournisseur connu en dernier
        uksort($groups, static fn ($a, $b) => [0 === $a, $a] <=> [0 === $b, $b]);

        return $this->json(array_values($groups));
    }

    #[Route('/alerts', methods: ['GET'])]
    public function alerts(ProductRepository $products, InvoiceRepository $invoices, CashClosureRepository $closures, \App\Service\Treasury\TreasuryService $treasury, \App\Service\Leak\LeakAnalyzer $leaks, \App\Service\Payroll\StaffRequestAccess $staff, \App\Service\Hr\ContractAlerts $contracts, \App\Service\Reservations\Reservations $reservations): JsonResponse
    {
        $cafe = $this->cafe();
        // Échéances dans les 3 jours ou en retard
        $due = $treasury->schedule($cafe, new \DateTimeImmutable('today'), 3);

        return $this->json([
            'lowStock' => array_map($this->presenter->product(...), $products->belowThreshold($cafe)),
            'invoicesToVerify' => \count($invoices->forCafe($cafe, DocumentStatus::ToVerify, 500)),
            'closuresToVerify' => \count($closures->forCafe($cafe, DocumentStatus::ToVerify, 500)),
            'paymentsDue' => $due,
            // Alertes anti-fuite (formule Premium) : fuites probables d'hier et d'aujourd'hui
            'leaks' => $cafe->hasFeature(\App\Enum\Feature::LeakTeam)
                ? array_map(static fn ($p) => ['productId' => $p['productId'], 'product' => $p['product'], 'gapValue' => $p['gapValue'], 'gapPct' => $p['gapPct']],
                    // Moins d'un dinar : pas de quoi déranger le gérant
                    array_values(array_filter($leaks->estimate($cafe, new \DateTimeImmutable('yesterday'), new \DateTimeImmutable('today'))['leaks'], static fn ($p) => $p['gapValue'] >= 1000)))
                : [],
            // Demandes de l'équipe (congé, arrêt maladie, document) qui attendent une réponse de ce compte
            'staffRequests' => $this->getUser() instanceof \App\Entity\User ? $staff->toDecide($this->getUser(), $cafe) : 0,
            // Contrats à durée déterminée qui se terminent dans le mois : le propriétaire décide de les prolonger
            'contractsEnding' => $this->getUser() instanceof \App\Entity\User && \App\Enum\AccountRole::Owner === $this->getUser()->getRole() ? $contracts->ending($cafe) : [],
            // Demandes de réservation en ligne à confirmer (gérant et propriétaire)
            'reservationsToConfirm' => $cafe->hasFeature(\App\Enum\Feature::Reservations) && $this->isGranted('ROLE_MANAGER') ? \count($reservations->pending($cafe)) : 0,
        ]);
    }
}
