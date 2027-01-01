<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\Article;
use App\Entity\CustomerAccount;
use App\Entity\RegisterTicket;
use App\Entity\User;
use App\Service\Register\CustomerCredits;
use App\Service\Register\RegisterSales;
use App\Service\Register\TillPreparation;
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
    public function index(RegisterSales $sales, \App\Service\Stock\Availability $availability, \App\Service\Analytics\BestSellers $best, \App\Service\Analytics\GoalSales $goals): JsonResponse
    {
        $articles = $this->em->getRepository(Article::class)->findBy(['cafe' => $this->cafe()], ['position' => 'ASC', 'name' => 'ASC']);
        $states = $availability->of($this->cafe(), $articles);
        $top = $best->ranks($this->cafe());
        $goal = $goals->today($this->cafe());
        $tickets = $sales->today($this->cafe());
        $paid = array_filter($tickets, static fn (RegisterTicket $t) => $t->isPaid());
        $sum = static fn (string $m) => array_sum(array_map(static fn (RegisterTicket $t) => $m === $t->getPaymentMethod() ? $t->getTotal() : 0, $paid));

        return $this->json([
            'articles' => array_values(array_map(static fn (Article $a) => [
                // Grisé, sans bloquer la vente : le client a parfois déjà l'article en main
                'unavailable' => $states[$a->getId()]['unavailable'],
                'id' => $a->getId(), 'name' => $a->getName(), 'shortName' => $a->getShortName(), 'category' => $a->getCategory(), 'salePrice' => $a->getSalePrice(), 'hasPhoto' => null !== $a->getPhoto(), 'timedPrices' => \App\Service\Menu\TimedPrices::schedule($a), 'soldByWeight' => $a->isSoldByWeight(), 'station' => \App\Service\Menu\ArticleOptions::station($a), 'options' => $availability->offered($a, $states), 'top' => $top[$a->getId()] ?? null, 'goal' => $goal[$a->getName()] ?? null,
            ], array_filter($articles, static fn (Article $a) => $a->getSalePrice() > 0))),
            'tickets' => array_map($this->view(...), $tickets),
            // Les totaux du jour (dont les espèces attendues) ne sont pas montrés à qui compte le tiroir sans voir l'argent :
            // il compte d'abord, l'écart est calculé ensuite
            'totals' => null !== $this->account() && !$this->cafe()->showsMoneyTo($this->account()) ? ['count' => \count($paid)] : [
                'count' => \count($paid), 'total' => $sum('cash') + $sum('card') + $sum('d17') + $sum('credit'),
                'cash' => $sum('cash'), 'card' => $sum('card'), 'd17' => $sum('d17'), 'credit' => $sum('credit'),
            ],
            'businessDate' => $this->cafe()->businessDay()->format('Y-m-d'),
            // Clients à crédit déjà connus, pour les retrouver d'un geste
            'customers' => array_map(static fn (CustomerAccount $c) => $c->getName(), $this->em->getRepository(CustomerAccount::class)->findBy(['cafe' => $this->cafe()], ['name' => 'ASC'], 200)),
            'canCancel' => $this->isGranted('ROLE_MANAGER'),
            'canSell' => null === $this->account() || $this->cafe()->allowsTill($this->account()),
        ]);
    }

    /**
     * Vente : { lines: [{ articleId, quantity } ou { articleId, grams } pour un article vendu au poids], payment: "cash"|"card"|"d17"|"credit", received? (millimes),
     * customer? (nom du client, pour le crédit), clientRef? (référence de l'appareil : une vente renvoyée ne compte qu'une fois),
     * loyalty? ({ phone, name?, gift?: { articleId } } : carte de fidélité du client),
     * soldAt? (heure de la vente sur l'appareil, pour une vente retenue faute de réseau) }
     */
    #[Route('/sell', methods: ['POST'])]
    public function sell(Request $request, RegisterSales $sales, \App\Service\Loyalty\Loyalty $loyalty): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $lines = [];
        foreach ($in->list('lines') as $l) {
            $lines[] = $l->has('grams') && !$l->isNull('grams')
                ? ['articleId' => (int) $l->int('articleId'), 'grams' => (int) $l->int('grams', 0)]
                : ['articleId' => (int) $l->int('articleId'), 'quantity' => (int) $l->int('quantity', 0), 'options' => \App\Service\Menu\ArticleOptions::chosen($l)];
        }
        $received = $in->has('received') ? $in->int('received') : null;
        $ticket = $loyalty->sell($this->cafe(), $in, $this->account(), fn (?int $offered, ?callable $check) => $sales->sell($this->cafe(), $this->account(), $lines, (string) $in->string('payment', 'cash', 6), $received, $in->string('customer', null, 80), $in->string('clientRef', null, 40), self::moment($in->string('soldAt', null, 40)), $offered, $check));

        return $this->json($this->view($ticket), 201);
    }

    /** Crédits clients : qui doit combien */
    #[Route('/credits', methods: ['GET'])]
    public function credits(CustomerCredits $credits): JsonResponse
    {
        $list = $credits->balances($this->cafe());

        return $this->json([
            'customers' => $list,
            'total' => array_sum(array_map(static fn (array $c) => max(0, $c['owed']), $list)),
        ]);
    }

    /** Détail d'un client : tickets à crédit et remboursements */
    #[Route('/credits/{id}', methods: ['GET'], requirements: ['id' => '\d+'])]
    public function credit(int $id, CustomerCredits $credits): JsonResponse
    {
        $customer = $this->own(CustomerAccount::class, $id);

        return $this->json(['id' => $customer->getId(), 'name' => $customer->getName(), 'phone' => $customer->getPhone(), 'creditLimit' => $customer->getCreditLimit(),
            'owed' => $credits->owed($customer), 'history' => $credits->history($customer)]);
    }

    /** Fiche client (gérant) : { name?, phone?, creditLimit? (millimes, 0 : sans plafond) } */
    #[Route('/credits/{id}', methods: ['PATCH'], requirements: ['id' => '\d+'])]
    public function updateCredit(int $id, Request $request, CustomerCredits $credits): JsonResponse
    {
        $this->denyAccessUnlessGranted('ROLE_MANAGER');
        $customer = $this->own(CustomerAccount::class, $id);
        $in = Payload::fromRequest($request);
        if ($in->has('name')) {
            $customer->rename($in->requiredString('name', 80));
        }
        if ($in->has('phone')) {
            $customer->setPhone($in->string('phone', null, 30));
        }
        if ($in->has('creditLimit')) {
            $customer->setCreditLimit($in->positiveInt('creditLimit'));
        }
        $this->flushUnique('Un autre client porte déjà ce nom.');

        return $this->credit($id, $credits);
    }

    /** « Il a payé » : { amount (millimes), payment: "cash"|"card"|"d17" } */
    #[Route('/credits/{id}/payment', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function repay(int $id, Request $request, CustomerCredits $credits): JsonResponse
    {
        $customer = $this->own(CustomerAccount::class, $id);
        if (null !== $this->account() && !$this->cafe()->allowsTill($this->account())) {
            throw new \App\Exception\BusinessRuleException(['Le propriétaire n\'a pas ouvert la caisse à votre compte.']);
        }
        $in = Payload::fromRequest($request);
        $credits->repay($customer, (int) $in->int('amount'), (string) $in->string('payment', 'cash', 6), $this->account());

        return $this->credit($id, $credits)->setStatusCode(201);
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

    /** Passe le ticket au bar ou en cuisine : il s'affiche sur l'écran de préparation. */
    #[Route('/tickets/{id}/prepare', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function prepare(int $id, TillPreparation $preparation): JsonResponse
    {
        $this->preparationOpen();
        $ticket = $this->own(RegisterTicket::class, $id);
        $preparation->send($ticket);

        return $this->json($this->view($ticket));
    }

    /** « C'est prêt » : { station?: kitchen|bar, line?: id, ready?: true }, comme pour une commande de table. */
    #[Route('/tickets/{id}/ready', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function ready(int $id, Request $request, TillPreparation $preparation): JsonResponse
    {
        $this->preparationOpen();
        $ticket = $this->own(RegisterTicket::class, $id);
        $in = Payload::fromRequest($request);
        $preparation->markReady($ticket, self::station($in->string('station')), (bool) $in->bool('ready', true), $in->int('line'));

        return $this->json($this->view($ticket));
    }

    /** Bon de préparation à imprimer (80 mm), sans prix : ?station=kitchen|bar. */
    #[Route('/tickets/{id}/kitchen-ticket', methods: ['GET'], requirements: ['id' => '\d+'])]
    public function kitchenTicket(int $id, Request $request): Response
    {
        $ticket = $this->own(RegisterTicket::class, $id);
        if (null === $ticket->getPreparation()) {
            throw $this->createNotFoundException();
        }
        $station = self::station($request->query->get('station'));

        return $this->render('orders/kitchen_ticket.html.twig', ['words' => \App\Service\Trade\Lexicon::for($this->cafe()->getBusinessType()), 'order' => TillPreparation::view($ticket, $station), 'station' => $station, 'validatedAt' => TillPreparation::sentAt($ticket)]);
    }

    /** L'écran de préparation va avec les commandes des tables. */
    private function preparationOpen(): void
    {
        if (!$this->cafe()->hasFeature(\App\Enum\Feature::ExpressOrder)) {
            throw new \App\Exception\BusinessRuleException(['L\'écran de préparation n\'est pas ouvert : choisissez aussi les commandes des tables dans les réglages.']);
        }
    }

    private static function station(mixed $value): ?string
    {
        return \in_array($value, [\App\Service\Menu\ArticleOptions::KITCHEN, \App\Service\Menu\ArticleOptions::BAR], true) ? $value : null;
    }

    /** Ticket à imprimer (80 mm) */
    #[Route('/tickets/{id}/ticket', methods: ['GET'], requirements: ['id' => '\d+'])]
    public function ticket(int $id, \App\Service\Fiscal\FiscalJournal $journal): Response
    {
        $ticket = $this->own(RegisterTicket::class, $id);
        $byRate = [];
        foreach ($ticket->getLines() as $l) {
            foreach (\App\Service\Menu\MenuParts::vat($l['parts'] ?? [], $l['vatRate'] ?? 0, $l['quantity'] * $l['unitPrice'], $l['quantity']) as $rate => $amount) {
                $byRate[$rate] = ($byRate[$rate] ?? 0) + $amount;
            }
        }
        ksort($byRate);
        $vat = [];
        foreach ($byRate as $rate => $ttc) {
            $ht = (int) round($ttc * 100 / (100 + $rate));
            $vat[] = ['rate' => $rate, 'base' => $ht, 'tax' => $ttc - $ht];
        }

        return $this->render('till/ticket.html.twig', ['t' => $ticket, 'cafe' => $ticket->getCafe(), 'vat' => $vat, 'number' => sprintf('%06d', $ticket->getTicketNumber()),
            'method' => RegisterTicket::LABELS[$ticket->getPaymentMethod()] ?? $ticket->getPaymentMethod(), 'hash' => $journal->shortHash($ticket->getCafe(), $journal::till($ticket))]);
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
            'paymentChanges' => $t->getPaymentChanges(),
            'customer' => $t->getCustomer()?->getName(),
            'total' => $t->getTotal(),
            'received' => $t->getReceived(),
            'change' => $t->getChange(),
            'lines' => array_map(static fn (array $l) => ['label' => $l['label'], 'quantity' => $l['quantity'], 'unitPrice' => $l['unitPrice'], 'amount' => $l['quantity'] * $l['unitPrice']], $t->getLines()),
            'cancelled' => !$t->isPaid(),
            'reason' => $t->getReason(),
            // Déjà passé au bar ou en cuisine
            'sent' => null !== $t->getPreparation(),
        ];
    }

    public static function moment(?string $value): ?\DateTimeImmutable
    {
        try {
            return null === $value || '' === $value ? null : new \DateTimeImmutable($value);
        } catch (\Exception) {
            return null;
        }
    }

    private function flushUnique(string $message): void
    {
        try {
            $this->em->flush();
        } catch (\Doctrine\DBAL\Exception\UniqueConstraintViolationException) {
            throw new \App\Exception\BusinessRuleException([$message]);
        }
    }

    private function account(): ?User
    {
        $user = $this->getUser();

        return $user instanceof User ? $user : null;
    }
}
