<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\TableOrder;
use App\Entity\User;
use App\Enum\OrderStatus;
use App\Repository\TableOrderRepository;
use App\Service\Orders\ExpressOrders;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\HttpFoundation\Response;
use Symfony\Component\Routing\Attribute\Route;

/**
 * Écran Commandes : commandes express envoyées depuis les tables, à valider, refuser, servir ou annuler.
 * Ouvert au propriétaire, au gérant et aux employés ; l'annulation d'une commande validée est réservée au gérant.
 */
#[Route('/api/orders')]
final class OrderController extends ApiController
{
    /** ?status=pending|active|today : en attente, à traiter (en attente + en préparation), ou toutes celles du jour */
    #[Route('', methods: ['GET'])]
    public function list(Request $request, TableOrderRepository $orders, ExpressOrders $service): JsonResponse
    {
        // Les commandes en attente depuis trop longtemps expirent avant d'être montrées
        $service->expireOverdue($this->cafe());
        $items = match ((string) $request->query->get('status', 'today')) {
            'pending' => $orders->forCafe($this->cafe(), [OrderStatus::Pending]),
            'active' => $orders->forCafe($this->cafe(), [OrderStatus::Pending, OrderStatus::Validated]),
            default => $orders->forCafe($this->cafe(), [], $this->cafe()->businessDayStart()),
        };

        return $this->json(array_map($this->presenter->order(...), $items));
    }

    /** Carte pour la prise de commande du serveur : articles avec un prix, rangés comme un repas. */
    #[Route('/articles', methods: ['GET'])]
    public function articles(\App\Repository\ArticleRepository $articles): JsonResponse
    {
        $out = [];
        foreach ($articles->findBy(['cafe' => $this->cafe()], ['name' => 'ASC']) as $a) {
            if ($a->getSalePrice() > 0 && $a->isVisibleOnMenu()) {
                $out[] = ['id' => $a->getId(), 'name' => $a->getName(), 'category' => $a->getCategory(), 'salePrice' => $a->getSalePrice(), 'rank' => \App\Service\Menu\CourseOrder::rank($a->getCategory() ?? '')];
            }
        }
        usort($out, static fn ($x, $y) => [$x['rank'], $x['category'] ?? ''] <=> [$y['rank'], $y['category'] ?? '']);

        return $this->json($out);
    }

    /** Commande prise par le serveur : { tableId, lines: [{ articleId, quantity }], note? } ; validée aussitôt. */
    #[Route('', methods: ['POST'])]
    public function take(Request $request, ExpressOrders $service): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $table = $this->own(\App\Entity\DiningTable::class, (int) $in->int('tableId'));
        $lines = [];
        foreach ($in->list('lines') as $l) {
            $lines[] = ['articleId' => (int) $l->int('articleId'), 'quantity' => (int) $l->int('quantity', 0)];
        }
        $order = $service->take($table, $lines, $in->string('note', null, 200), $this->account(), $in->string('clientRef', null, 40));

        return $this->json($this->presenter->order($order) + ['stockWarnings' => $this->stockWarnings($order)], 201);
    }

    #[Route('/{id}', methods: ['GET'], requirements: ['id' => '\d+'])]
    public function show(int $id, ExpressOrders $service): JsonResponse
    {
        $order = $this->own(TableOrder::class, $id);
        $service->expireIfOverdue($order);

        return $this->json($this->presenter->order($order));
    }

    /** Validation : { lines?: [{ id, quantity }] } pour baisser une quantité (0 : article épuisé). */
    #[Route('/{id}/validate', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function validate(int $id, Request $request, ExpressOrders $service): JsonResponse
    {
        $order = $this->own(TableOrder::class, $id);
        $quantities = [];
        foreach (Payload::fromRequest($request)->list('lines') as $l) {
            $quantities[(int) $l->int('id')] = (int) $l->int('quantity', 0);
        }
        $service->validate($order, $this->account(), $quantities);

        return $this->json($this->presenter->order($order) + ['stockWarnings' => $this->stockWarnings($order)]);
    }

    /** Refus : { reason? }, montré au client (« Plus de citronnade »…). */
    #[Route('/{id}/reject', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function reject(int $id, Request $request, ExpressOrders $service): JsonResponse
    {
        $order = $this->own(TableOrder::class, $id);
        $service->reject($order, $this->account(), Payload::fromRequest($request)->string('reason', null, 200));

        return $this->json($this->presenter->order($order));
    }

    /** Servie : { payment?: "cash"|"card" } (espèces par défaut). */
    #[Route('/{id}/served', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function served(int $id, Request $request, ExpressOrders $service): JsonResponse
    {
        $order = $this->own(TableOrder::class, $id);
        $service->serve($order, Payload::fromRequest($request)->string('payment', null, 6));

        return $this->json($this->presenter->order($order));
    }

    /** Moyen de paiement corrigé après coup : { payment: "cash"|"card" }. */
    #[Route('/{id}/payment', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function payment(int $id, Request $request, ExpressOrders $service): JsonResponse
    {
        $order = $this->own(TableOrder::class, $id);
        $user = $this->getUser();
        $service->setPayment($order, (string) Payload::fromRequest($request)->string('payment', '', 6), $user instanceof User ? $user : null, $this->isGranted('ROLE_MANAGER'));

        return $this->json($this->presenter->order($order));
    }

    /** Client parti sans payer (gérant) : { reason? }. La vente reste, aucun argent n'est attendu dans le tiroir. */
    #[Route('/{id}/unpaid', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function unpaid(int $id, Request $request, ExpressOrders $service): JsonResponse
    {
        $this->denyAccessUnlessGranted('ROLE_MANAGER');
        $order = $this->own(TableOrder::class, $id);
        $service->markUnpaid($order, $this->account(), Payload::fromRequest($request)->string('reason', null, 200));

        return $this->json($this->presenter->order($order));
    }

    /** Tables servies pas encore réglées pour la journée en cours */
    #[Route('/open', methods: ['GET'])]
    public function open(ExpressOrders $service): JsonResponse
    {
        return $this->json(array_map($this->presenter->order(...), $service->openTables($this->cafe(), $this->cafe()->businessDay())));
    }

    /** Annulation d'une commande validée par erreur (gérant) : { reason? }. Vente et sortie de stock défaites. */
    #[Route('/{id}/cancel', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function cancel(int $id, Request $request, ExpressOrders $service): JsonResponse
    {
        $this->denyAccessUnlessGranted('ROLE_MANAGER');
        $order = $this->own(TableOrder::class, $id);
        $service->cancel($order, $this->account(), Payload::fromRequest($request)->string('reason', null, 200));

        return $this->json($this->presenter->order($order));
    }

    /** Ticket à imprimer (80 mm) : ticket de la commande, ou ticket d'annulation. */
    #[Route('/{id}/ticket', methods: ['GET'], requirements: ['id' => '\d+'])]
    public function ticket(int $id): Response
    {
        $order = $this->own(TableOrder::class, $id);
        if (null === $order->getTicketNumber()) {
            throw $this->createNotFoundException();
        }

        return $this->render('orders/ticket.html.twig', ['order' => $order, 'cafe' => $order->getCafe(), 'ticket' => $this->presenter->ticket($order)]);
    }

    private function account(): ?User
    {
        $user = $this->getUser();

        return $user instanceof User ? $user : null;
    }

    /** @return list<string> produits que la commande a fait passer sous zéro */
    private function stockWarnings(TableOrder $order): array
    {
        $products = [];
        foreach ($order->getLines() as $line) {
            foreach ($line->getArticle()?->getRecipe() ?? [] as $recipe) {
                $product = $recipe->getProduct();
                if ($product->getQuantity() < 0) {
                    $products[$product->getName()] = sprintf('« %s » : stock insuffisant, le stock passe sous zéro. Saisissez la facture d\'achat ou corrigez le stock.', $product->getName());
                }
            }
        }

        return array_values($products);
    }
}
