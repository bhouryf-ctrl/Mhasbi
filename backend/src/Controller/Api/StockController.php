<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\PlanningRules;
use App\Entity\Product;
use App\Entity\PurchaseOrder;
use App\Entity\StockCount;
use App\Entity\StockMovement;
use App\Entity\Supplier;
use App\Enum\DocumentStatus;
use App\Enum\MovementType;
use App\Exception\BusinessRuleException;
use App\Repository\CashClosureRepository;
use App\Repository\InvoiceRepository;
use App\Repository\ProductRepository;
use App\Repository\StockMovementRepository;
use App\Service\Register\DayState;
use App\Service\Stock\HandoverCorrection;
use App\Service\Stock\PurchaseOrders;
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
    public function stock(ProductRepository $products, PurchaseOrders $orders): JsonResponse
    {
        // « À commander » : la même liste que l'écran Produits à commander, sans ce qui est déjà commandé
        $ordered = $orders->ordered($this->cafe());
        $items = array_map(fn (Product $p) => $this->presenter->product($p) + ['ordered' => $ordered[$p->getId()] ?? 0, 'toOrder' => PurchaseOrders::isToOrder($p, $ordered)], $products->withLots($this->cafe()));

        // Repères en lecture seule pour l'en-tête de l'écran : pertes du mois et dernier inventaire
        $month = new \DateTimeImmutable('first day of this month');
        $q = $this->em->createQueryBuilder()->from(\App\Entity\StockMovement::class, 'm')->join('m.product', 'p')
            ->where('p.cafe = :cafe AND m.type = :type AND m.cancelled = false')->setParameter('cafe', $this->cafe());
        $losses = (int) (clone $q)->select('COALESCE(SUM(ABS(m.value)), 0)')->andWhere('m.occurredOn >= :from')
            ->setParameter('type', MovementType::Loss)->setParameter('from', $month)->getQuery()->getSingleScalarResult();
        // Un vrai inventaire, même sans écart ; le comptage d'une fin de service n'en est pas un
        $last = $this->em->createQuery('SELECT MAX(s.countedOn) FROM App\Entity\StockCount s WHERE s.cafe = :cafe AND s.service IS NULL AND s.cancelled = false')
            ->setParameter('cafe', $this->cafe())->getSingleScalarResult();

        return $this->json([
            'valuationMethod' => $this->cafe()->getValuationMethod()->value,
            'totalValue' => array_sum(array_column($items, 'value')),
            'monthLosses' => $losses,
            'lastInventory' => null === $last ? null : substr((string) $last, 0, 10),
            'products' => $items,
            // Pertes du jour, avec de quoi annuler une saisie faite par erreur
            'dayLosses' => array_map(fn (StockMovement $m) => $this->presenter->movement($m) + ['productId' => $m->getProduct()->getId(), 'product' => $m->getProduct()->getName(), 'unit' => $m->getProduct()->getUnit()->value],
                $this->em->getRepository(StockMovement::class)->findBy(['cafe' => $this->cafe(), 'type' => MovementType::Loss, 'cancelled' => false, 'occurredOn' => $this->cafe()->businessDay()], ['id' => 'DESC'], 100)),
        ]);
    }

    /** Annule une perte notée par erreur : le stock revient, l'historique garde la perte et son annulation. */
    #[Route('/stock/movements/{id}/cancel', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function cancelLoss(int $id, StockLedger $ledger): JsonResponse
    {
        $movement = $this->own(StockMovement::class, $id);
        $reverse = $this->em->wrapInTransaction(function () use ($movement, $ledger): StockMovement {
            $this->em->lock($this->cafe(), LockMode::PESSIMISTIC_WRITE);
            $this->em->refresh($movement);
            if (MovementType::Loss !== $movement->getType()) {
                throw new BusinessRuleException(['Seule une perte peut être annulée ici.']);
            }
            if ($movement->isCancelled()) {
                throw new BusinessRuleException(['Cette perte est déjà annulée.']);
            }
            $this->assertNotCountedSince([$movement->getProduct()], $movement->getCreatedAt());

            return $ledger->reverse($movement);
        });

        return $this->json($this->presenter->movement($reverse), 201);
    }

    /** Annule un inventaire enregistré par erreur : le stock d'avant revient, les comptages restent notés comme annulés. */
    #[Route('/inventory/{batch}/cancel', methods: ['POST'], requirements: ['batch' => '[a-f0-9]{16}'])]
    public function cancelInventory(string $batch, StockLedger $ledger): JsonResponse
    {
        $cancelled = $this->em->wrapInTransaction(function () use ($batch, $ledger): int {
            $this->em->lock($this->cafe(), LockMode::PESSIMISTIC_WRITE);
            $counts = $this->em->getRepository(StockCount::class)->findBy(['cafe' => $this->cafe(), 'batch' => $batch]);
            if ([] === $counts) {
                throw $this->createNotFoundException();
            }
            if ($counts[0]->isCancelled()) {
                throw new BusinessRuleException(['Cet inventaire est déjà annulé.']);
            }
            $this->assertNotCountedSince(array_map(static fn (StockCount $c) => $c->getProduct(), $counts), max(array_map(static fn (StockCount $c) => $c->getCreatedAt(), $counts)), $batch);
            foreach ($counts as $count) {
                $count->cancel();
            }
            foreach ($this->em->getRepository(StockMovement::class)->findBy(['cafe' => $this->cafe(), 'batch' => $batch, 'cancelled' => false]) as $movement) {
                $ledger->reverse($movement);
            }

            return \count($counts);
        });

        return $this->json(['cancelled' => $cancelled]);
    }

    /**
     * Compté depuis : le stock affiché est celui du comptage, l'annulation le rendrait faux.
     *
     * @param list<Product> $products
     */
    private function assertNotCountedSince(array $products, \DateTimeImmutable $since, ?string $batch = null): void
    {
        $count = $this->em->createQuery('SELECT s FROM App\Entity\StockCount s WHERE s.product IN (:products) AND s.cancelled = false AND s.createdAt > :since AND (s.batch IS NULL OR s.batch <> :batch) ORDER BY s.id ASC')
            ->setParameter('products', $products)->setParameter('since', $since, 'datetime_immutable')->setParameter('batch', $batch ?? '')->setMaxResults(1)->getOneOrNullResult();
        if (null !== $count) {
            throw new BusinessRuleException([sprintf('« %s » a été compté depuis : le stock est déjà juste, il n\'y a rien à annuler.', $count->getProduct()->getName())]);
        }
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
        $movement = $ledger->loss($product, $quantity, $in->date('date') ?? $this->cafe()->businessDay(), $in->requiredString('reason'));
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
        $date = $in->date('date') ?? $this->cafe()->businessDay();
        $gaps = [];
        $batch = bin2hex(random_bytes(8));

        $this->em->wrapInTransaction(function () use ($in, $ledger, $date, $batch, &$gaps): void {
            foreach ($in->list('counts') as $count) {
                $product = $this->own(Product::class, $count->int('productId'));
                $counted = (int) $count->positiveInt('counted');
                if ($counted < 0) {
                    throw new BusinessRuleException([sprintf('« %s » : la quantité comptée ne peut pas être négative.', $product->getName())]);
                }
                $theoretical = $product->getQuantity();
                // Comptage gardé tel quel pour le contrôle anti-fuite (même sans écart)
                $this->em->persist(new StockCount($product, $date, null, $counted, $theoretical, $batch));
                $movement = $ledger->adjustTo($product, $counted, $date);
                $movement?->setBatch($batch);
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
            'batch' => $batch,
            'totalGapValue' => array_sum(array_column($gaps, 'value')),
            'gaps' => $gaps,
        ]);
    }

    /** Services de la journée proposés à la passation (sans dépendre du planning, qui peut être fermé). */
    #[Route('/handover', methods: ['GET'])]
    public function handoverServices(DayState $state): JsonResponse
    {
        $this->assertHandover();
        $rules = $this->em->getRepository(PlanningRules::class)->findOneBy(['cafe' => $this->cafe()]) ?? new PlanningRules($this->cafe());
        $products = $this->em->getRepository(Product::class)->findBy(['cafe' => $this->cafe(), 'shiftCheck' => true], ['name' => 'ASC']);

        return $this->json([
            'services' => array_map(static fn (array $s) => ['label' => $s['label'], 'start' => $s['start'], 'end' => $s['end']], $rules->getShifts()),
            // Déjà noté aujourd'hui, à relire ou à corriger
            'recorded' => $state->handovers($this->cafe(), $this->cafe()->businessDay(), $this->isGranted('ROLE_MANAGER')),
            'closing' => ['closed' => null !== $state->closing($this->cafe(), $this->cafe()->businessDay())],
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
     * { date?, service: « Matin »…, counts: [{ productId, remaining?, broken? }], replace? }.
     * « replace » (gérant, ou casse seule à compléter) remplace ce qui était noté pour ce service ; une liste vide l'annule.
     * La casse est enregistrée en perte, puis le stock est ajusté au restant compté ;
     * l'écart (restant compté – restant attendu après casse) est renvoyé pour chaque produit.
     */
    #[Route('/handover', methods: ['POST'])]
    public function handover(Request $request, StockLedger $ledger, \App\Service\Leak\LeakAnalyzer $leaks, DayState $state, HandoverCorrection $correction): JsonResponse
    {
        $this->assertHandover();
        $in = Payload::fromRequest($request);
        $date = $in->date('date') ?? $this->cafe()->businessDay();
        $service = $in->string('service', null, 30) ?: 'Service';
        $rows = [];
        $state->assertOpen($this->cafe(), $date);
        $replace = true === $in->bool('replace');
        $user = $this->getUser();
        $user = $user instanceof \App\Entity\User ? $user : null;
        $this->em->wrapInTransaction(function () use ($in, $ledger, $date, $service, $replace, $user, $correction, &$rows): void {
            // Verrou sur l'établissement : deux envois simultanés passent l'un après l'autre, le second est refusé
            $this->em->lock($this->cafe(), LockMode::PESSIMISTIC_WRITE);
            // Un double envoi (double appui sur un téléphone lent) compterait la casse deux fois
            // Un compte juste ne laisse aucun mouvement de stock : le comptage lui-même suffit
            $already = $correction->counted($this->cafe(), $date, $service) || 0 < (int) $this->em->createQuery(
                'SELECT COUNT(m.id) FROM App\Entity\StockMovement m WHERE m.cafe = :cafe AND m.occurredOn = :date AND LOWER(m.reason) IN (:reasons)'
            )
                ->setParameter('cafe', $this->cafe())
                ->setParameter('date', $date, 'date_immutable')
                ->setParameter('reasons', [mb_strtolower("Casse · $service"), mb_strtolower("Passation · $service")])
                ->getSingleScalarResult();
            $old = [];
            if ($already && $replace) {
                // Un employé complète la casse déjà notée ; corriger des restants comptés revient au gérant
                if (!$this->isGranted('ROLE_MANAGER') && $correction->counted($this->cafe(), $date, $service)) {
                    throw new BusinessRuleException(['Les restants sont déjà comptés. Demandez au gérant de les corriger.']);
                }
                $old = $correction->undo($this->cafe(), $date, $service);
            } elseif ($already) {
                throw new BusinessRuleException([sprintf('La passation du service « %s » est déjà enregistrée pour le %s.', $service, $date->format('d/m/Y'))]);
            }

            foreach ($in->list('counts') as $count) {
                $product = $this->own(Product::class, $count->int('productId'));
                $remaining = $count->positiveInt('remaining');
                $broken = (int) $count->positiveInt('broken', 0);
                if (null === $remaining && 0 === $broken) {
                    continue;
                }
                if (($remaining ?? 0) < 0 || $broken < 0) {
                    throw new BusinessRuleException([sprintf('« %s » : les quantités ne peuvent pas être négatives.', $product->getName())]);
                }
                $start = $product->getQuantity();
                $lossValue = 0;
                if ($broken > 0) {
                    $lossValue = $ledger->loss($product, $broken, $date, "Casse · $service")->getValue();
                }
                $expected = $product->getQuantity();
                if (null === $remaining) {
                    // Casse seule : la perte est notée, le reste n'a pas été compté
                    $rows[] = ['productId' => $product->getId(), 'product' => $product->getName(), 'unit' => $product->getUnit()->value, 'before' => $start,
                        'broken' => $broken, 'brokenValue' => -$lossValue, 'expected' => $expected, 'remaining' => null, 'gap' => 0, 'gapValue' => 0];
                    continue;
                }
                $target = HandoverCorrection::target($old[$product->getId()] ?? null, $remaining);
                $expected += $remaining - $target;
                $this->em->persist((new StockCount($product, $date, $service, $remaining, $expected))->setCountedBy($user));
                $movement = $ledger->adjustTo($product, $target, $date, "Passation · $service");
                $rows[] = [
                    'productId' => $product->getId(),
                    'product' => $product->getName(),
                    'unit' => $product->getUnit()->value,
                    'before' => $start,
                    'broken' => $broken,
                    'brokenValue' => -$lossValue,
                    'expected' => $expected,
                    'remaining' => $remaining,
                    'gap' => $remaining - $expected,
                    'gapValue' => $movement?->getValue() ?? 0,
                ];
            }
            $correction->settle($old);
        });
        if ([] === $rows && !$replace) {
            throw new BusinessRuleException(['Indiquez le restant ou la casse d\'au moins un produit.']);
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

    /**
     * Bon de commande proposé, par fournisseur : ?days=7 pour tenir ce nombre de jours de ventes prévues
     * (1 à 30), en unités du fournisseur (cartons, bouteilles…) quand une facture l'a déjà appris.
     */
    #[Route('/purchase-order', methods: ['GET'])]
    public function purchaseOrder(Request $request, \App\Service\Stock\PurchasePlanner $planner): JsonResponse
    {
        return $this->json($planner->order($this->cafe(), max(1, min(30, $request->query->getInt('days', 7)))));
    }

    /** Commandes envoyées et pas encore reçues. */
    #[Route('/purchase-orders', methods: ['GET'])]
    public function sentOrders(PurchaseOrders $orders): JsonResponse
    {
        return $this->json(array_map(PurchaseOrders::present(...), $orders->waiting($this->cafe())));
    }

    /**
     * Note une commande envoyée au fournisseur : { supplierId?, lines: [{ productId, quantity (unité de base), packs, designation?, unitPrice? }] }.
     */
    #[Route('/purchase-orders', methods: ['POST'])]
    public function sendOrder(Request $request): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $supplier = null === $in->int('supplierId') ? null : $this->own(Supplier::class, $in->int('supplierId'));
        $lines = [];
        foreach ($in->list('lines') as $l) {
            $product = $this->own(Product::class, $l->int('productId'));
            $quantity = (int) $l->positiveInt('quantity', 0);
            if ($quantity <= 0) {
                continue;
            }
            $lines[] = ['productId' => $product->getId(), 'product' => $product->getName(), 'unit' => $product->getUnit()->value, 'quantity' => $quantity,
                'packs' => (float) $l->quantity('packs', $quantity), 'designation' => $l->string('designation'), 'unitPrice' => $l->positiveInt('unitPrice')];
        }
        if ([] === $lines) {
            throw new BusinessRuleException(['Ajoutez au moins un produit à la commande.']);
        }
        $order = new PurchaseOrder($this->cafe(), $supplier, $lines);
        $this->em->persist($order);
        $this->em->flush();

        return $this->json(PurchaseOrders::present($order), 201);
    }

    /** Commande annulée : ses produits redeviennent « à commander », la commande reste notée. */
    #[Route('/purchase-orders/{id}/cancel', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function cancelOrder(int $id): JsonResponse
    {
        $order = $this->own(PurchaseOrder::class, $id);
        if (!$order->isWaiting()) {
            throw new BusinessRuleException(['Cette commande est déjà reçue ou annulée.']);
        }
        $order->cancel();
        $this->em->flush();

        return $this->json(PurchaseOrders::present($order));
    }

    /** Hausses de prix des fournisseurs sur les dernières factures, avec les articles de la carte touchés. */
    #[Route('/price-alerts', methods: ['GET'])]
    public function priceAlerts(\App\Service\Stock\PurchasePlanner $planner): JsonResponse
    {
        return $this->json($planner->priceRises($this->cafe()));
    }

    /** Alertes : produits sous le seuil, documents en attente de validation, paiements à faire. */
    #[Route('/alerts', methods: ['GET'])]
    public function alerts(ProductRepository $products, InvoiceRepository $invoices, CashClosureRepository $closures, \App\Service\Treasury\TreasuryService $treasury, \App\Service\Leak\LeakAnalyzer $leaks, \App\Service\Payroll\StaffRequestAccess $staff, \App\Service\Hr\ContractAlerts $contracts, \App\Service\Reservations\Reservations $reservations, \App\Service\Stock\PurchasePlanner $planner, PurchaseOrders $orders): JsonResponse
    {
        $cafe = $this->cafe();
        $ordered = $orders->ordered($cafe);
        // Échéances dans les 3 jours ou en retard
        $due = $treasury->schedule($cafe, new \DateTimeImmutable('today'), 3);

        return $this->json([
            'lowStock' => array_map($this->presenter->product(...), array_values(array_filter($products->belowThreshold($cafe), static fn (Product $p) => PurchaseOrders::isToOrder($p, $ordered)))),
            'invoicesToVerify' => \count($invoices->forCafe($cafe, DocumentStatus::ToVerify, 500)),
            'closuresToVerify' => \count($closures->forCafe($cafe, DocumentStatus::ToVerify, 500)),
            'paymentsDue' => $due,
            // Hausses de prix des fournisseurs (45 derniers jours)
            'priceRises' => $planner->priceRises($cafe),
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
