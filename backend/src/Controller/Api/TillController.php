<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\Article;
use App\Entity\RegisterTicket;
use App\Entity\User;
use App\Service\Register\RegisterSales;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\HttpFoundation\Response;
use Symfony\Component\Routing\Attribute\Route;

/**
 * Caisse (mode de vente « Caisse ») : le serveur saisit chaque vente, ticket payé en espèces ou par carte.
 * Toute l'équipe vend ; l'annulation d'un ticket est réservée au gérant et au propriétaire.
 */
#[Route('/api/till')]
final class TillController extends ApiController
{
    /** Écran de caisse : articles vendables, tickets du jour et totaux. */
    #[Route('', methods: ['GET'])]
    public function index(RegisterSales $sales): JsonResponse
    {
        $articles = $this->em->getRepository(Article::class)->findBy(['cafe' => $this->cafe()], ['position' => 'ASC', 'name' => 'ASC']);
        $tickets = $sales->today($this->cafe());
        $paid = array_filter($tickets, static fn (RegisterTicket $t) => $t->isPaid());
        $sum = static fn (string $m) => array_sum(array_map(static fn (RegisterTicket $t) => $m === $t->getPaymentMethod() ? $t->getTotal() : 0, $paid));

        return $this->json([
            'articles' => array_values(array_map(static fn (Article $a) => [
                'id' => $a->getId(), 'name' => $a->getName(), 'category' => $a->getCategory(), 'salePrice' => $a->getSalePrice(), 'hasPhoto' => null !== $a->getPhoto(),
            ], array_filter($articles, static fn (Article $a) => $a->getSalePrice() > 0))),
            'tickets' => array_map($this->view(...), $tickets),
            'totals' => ['count' => \count($paid), 'total' => $sum('cash') + $sum('card'), 'cash' => $sum('cash'), 'card' => $sum('card')],
            'canCancel' => $this->isGranted('ROLE_MANAGER'),
        ]);
    }

    /** Vente : { lines: [{ articleId, quantity }], payment: "cash"|"card", received? (millimes) } */
    #[Route('/sell', methods: ['POST'])]
    public function sell(Request $request, RegisterSales $sales): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $lines = [];
        foreach ($in->list('lines') as $l) {
            $lines[] = ['articleId' => (int) $l->int('articleId'), 'quantity' => (int) $l->int('quantity', 0)];
        }
        $received = $in->has('received') ? $in->int('received') : null;
        $ticket = $sales->sell($this->cafe(), $this->account(), $lines, (string) $in->string('payment', 'cash', 4), $received);

        return $this->json($this->view($ticket), 201);
    }

    /** Moyen de paiement corrigé : { payment: "cash"|"card" } */
    #[Route('/tickets/{id}/payment', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function payment(int $id, Request $request, RegisterSales $sales): JsonResponse
    {
        $ticket = $this->own(RegisterTicket::class, $id);
        $sales->setPayment($ticket, (string) Payload::fromRequest($request)->string('payment', '', 4), $this->account(), $this->isGranted('ROLE_MANAGER'));

        return $this->json($this->view($ticket));
    }

    /** Annulation d'un ticket saisi par erreur (gérant) : { reason? } */
    #[Route('/tickets/{id}/cancel', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function cancel(int $id, Request $request, RegisterSales $sales): JsonResponse
    {
        $this->denyAccessUnlessGranted('ROLE_MANAGER');
        $ticket = $this->own(RegisterTicket::class, $id);
        $sales->cancel($ticket, $this->account(), Payload::fromRequest($request)->string('reason', null, 200));

        return $this->json($this->view($ticket));
    }

    /** Ticket à imprimer (80 mm) */
    #[Route('/tickets/{id}/ticket', methods: ['GET'], requirements: ['id' => '\d+'])]
    public function ticket(int $id): Response
    {
        $ticket = $this->own(RegisterTicket::class, $id);
        $byRate = [];
        foreach ($ticket->getLines() as $l) {
            $rate = $l['vatRate'] ?? 0;
            $byRate[$rate] = ($byRate[$rate] ?? 0) + $l['quantity'] * $l['unitPrice'];
        }
        ksort($byRate);
        $vat = [];
        foreach ($byRate as $rate => $ttc) {
            $ht = (int) round($ttc * 100 / (100 + $rate));
            $vat[] = ['rate' => $rate, 'base' => $ht, 'tax' => $ttc - $ht];
        }

        return $this->render('till/ticket.html.twig', ['t' => $ticket, 'cafe' => $ticket->getCafe(), 'vat' => $vat, 'number' => sprintf('%06d', $ticket->getTicketNumber())]);
    }

    /** @return array<string, mixed> */
    private function view(RegisterTicket $t): array
    {
        return [
            'id' => $t->getId(),
            'number' => sprintf('%06d', $t->getTicketNumber()),
            'createdAt' => $t->getCreatedAt()->format(\DATE_ATOM),
            'seller' => $t->getSellerName(),
            'payment' => $t->getPaymentMethod(),
            'paymentChange' => $t->getPaymentChange(),
            'total' => $t->getTotal(),
            'received' => $t->getReceived(),
            'change' => $t->getChange(),
            'lines' => array_map(static fn (array $l) => ['label' => $l['label'], 'quantity' => $l['quantity'], 'unitPrice' => $l['unitPrice'], 'amount' => $l['quantity'] * $l['unitPrice']], $t->getLines()),
            'cancelled' => !$t->isPaid(),
            'reason' => $t->getReason(),
        ];
    }

    private function account(): ?User
    {
        $user = $this->getUser();

        return $user instanceof User ? $user : null;
    }
}
