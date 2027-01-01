<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\TableOrder;
use App\Entity\User;
use App\Enum\OrderStatus;
use App\Exception\BusinessRuleException;
use App\Repository\TableOrderRepository;
use App\Service\Menu\ArticleOptions;
use App\Service\Orders\ExpressOrders;
use App\Service\Stock\Availability;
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
    public function list(Request $request, TableOrderRepository $orders, ExpressOrders $service, Availability $availability): JsonResponse
    {
        // Les commandes en attente depuis trop longtemps expirent avant d'être montrées
        $service->expireOverdue($this->cafe());
        $items = match ((string) $request->query->get('status', 'today')) {
            'pending' => $orders->forCafe($this->cafe(), [OrderStatus::Pending]),
            'active' => $orders->forCafe($this->cafe(), [OrderStatus::Pending, OrderStatus::Validated]),
            default => $orders->forCafe($this->cafe(), [], $this->cafe()->businessDayStart()),
        };

        // Une application pas encore à jour ne connaît que les tables : elle ne demande pas les autres commandes
        if ('1' !== $request->query->get('away')) {
            $items = array_values(array_filter($items, static fn (TableOrder $o) => null === $o->getAway()));
        }

        return $this->json($this->flagUnavailable($items, array_map($this->presenter->order(...), $items), $availability));
    }

    /**
     * Commande à valider dont un article n'est plus disponible depuis : l'équipe le voit avant d'accepter.
     *
     * @param list<TableOrder>           $orders
     * @param list<array<string, mixed>> $rows
     *
     * @return list<array<string, mixed>>
     */
    private function flagUnavailable(array $orders, array $rows, Availability $availability): array
    {
        $articles = [];
        foreach ($orders as $o) {
            foreach (OrderStatus::Pending === $o->getStatus() ? $o->getLines() : [] as $line) {
                if (null !== $a = $line->getArticle()) {
                    $articles[$a->getId()] = $a;
                }
            }
        }
        $states = $availability->of($this->cafe(), array_values($articles));
        foreach ($rows as &$row) {
            foreach ($row['lines'] as &$line) {
                $line['unavailable'] = 'pending' === $row['status'] && ($states[$line['articleId']]['unavailable'] ?? false);
            }
            unset($line);
        }

        return $rows;
    }

    /** Carte pour la prise de commande du serveur : articles avec un prix, rangés comme un repas. */
    #[Route('/articles', methods: ['GET'])]
    public function articles(\App\Repository\ArticleRepository $articles, Availability $availability, \App\Service\Analytics\BestSellers $best, \App\Service\Analytics\GoalSales $goals): JsonResponse
    {
        $out = [];
        $all = $articles->findBy(['cafe' => $this->cafe()], ['name' => 'ASC']);
        $states = $availability->of($this->cafe(), $all);
        $top = $best->ranks($this->cafe());
        $goal = $goals->today($this->cafe());
        foreach ($all as $a) {
            if ($a->getSalePrice() > 0 && $a->isVisibleOnMenu()) {
                $out[] = ['id' => $a->getId(), 'name' => $a->getName(), 'shortName' => $a->getShortName(), 'category' => $a->getCategory(), 'salePrice' => $a->getSalePrice(), 'hasPhoto' => null !== $a->getPhoto(), 'timedPrices' => \App\Service\Menu\TimedPrices::schedule($a), 'soldByWeight' => $a->isSoldByWeight(), 'station' => ArticleOptions::station($a), 'rank' => \App\Service\Menu\CourseOrder::rank($a->getCategory() ?? ''), 'options' => $availability->offered($a, $states), 'unavailable' => $states[$a->getId()]['unavailable'], 'top' => $top[$a->getId()] ?? null, 'goal' => $goal[$a->getName()] ?? null];
            }
        }
        usort($out, static fn ($x, $y) => [$x['rank'], $x['category'] ?? ''] <=> [$y['rank'], $y['category'] ?? '']);

        return $this->json($out);
    }

    /** Commande prise par le serveur : { tableId, lines: [{ articleId, quantity, grams? (vendu au poids), options?: [{ group, choice }], note? }], note?, guests?, clientRef?, takenAt? (prise sans internet) } ; validée aussitôt. */
    #[Route('', methods: ['POST'])]
    public function take(Request $request, ExpressOrders $service, \App\Service\Menu\MenuParts $menus): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $table = $this->own(\App\Entity\DiningTable::class, (int) $in->int('tableId'));
        $order = $service->take($table, self::lines($in), $in->string('note', null, 200), $this->account(), $in->string('clientRef', null, 40), $in->int('guests'), TillController::moment($in->string('takenAt', null, 40)));

        return $this->json($this->presenter->order($order) + ['stockWarnings' => $this->stockWarnings($order, $menus)], 201);
    }

    /**
     * Commande à emporter ou à livrer : { kind: "takeaway"|"delivery", lines, name?, phone?, address?, wantedAt?, fee?, note?, clientRef?, takenAt? }.
     * Livraison : nom, téléphone et adresse obligatoires. Validée aussitôt, comme à table.
     */
    #[Route('/away', methods: ['POST'])]
    public function away(Request $request, ExpressOrders $service, \App\Service\Menu\MenuParts $menus): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $away = ['kind' => (string) $in->string('kind', '', 10), 'name' => $in->string('name', null, 80), 'phone' => $in->string('phone', null, 30), 'address' => $in->string('address', null, 200),
            'wantedAt' => TillController::moment($in->string('wantedAt', null, 40)), 'fee' => $in->int('fee')];
        $order = $service->takeAway($this->cafe(), $away, self::lines($in), $in->string('note', null, 200), $this->account(), $in->string('clientRef', null, 40), TillController::moment($in->string('takenAt', null, 40)));

        return $this->json($this->presenter->order($order) + ['stockWarnings' => $this->stockWarnings($order, $menus)], 201);
    }

    /** Ce qu'il faut pour prendre une livraison : les livreurs possibles (l'équipe et les derniers venus) et les frais habituels. */
    #[Route('/away/form', methods: ['GET'])]
    public function awayForm(TableOrderRepository $orders, ExpressOrders $service): JsonResponse
    {
        $team = array_map(static fn (\App\Entity\Employee $e) => $e->getName(), $this->em->getRepository(\App\Entity\Employee::class)->findBy(['cafe' => $this->cafe(), 'active' => true], ['name' => 'ASC']));

        return $this->json(['couriers' => array_values(array_unique([...$orders->lastCouriers($this->cafe()), ...$team])), 'fee' => $service->usualFee($this->cafe())]);
    }

    /** Client déjà venu, retrouvé par son téléphone (?phone=) : { name, address } de sa dernière commande ; vide sinon. */
    #[Route('/away/customer', methods: ['GET'])]
    public function customer(Request $request, TableOrderRepository $orders): JsonResponse
    {
        $phone = ExpressOrders::phone((string) $request->query->get('phone'));
        $last = null === $phone || \strlen($phone) < 8 ? [] : $orders->awayOf($this->cafe(), $phone);

        return $this->json(['name' => $last[0]['customerName'] ?? null, 'address' => array_values(array_filter(array_column($last, 'address')))[0] ?? null, 'orders' => \count($last)]);
    }

    /** Encaissement : { orders?: [id], orderRefs?: [référence], payments: [{ method, amount }], payRef?, handed?: true } ; handed : remises au client. */
    #[Route('/away/pay', methods: ['POST'])]
    public function payAway(Request $request, ExpressOrders $service, \App\Service\Loyalty\Loyalty $loyalty): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $payments = [];
        foreach ($in->list('payments') as $p) {
            $payments[] = ['method' => (string) $p->string('method', 'cash', 6), 'amount' => (int) $p->positiveInt('amount', 0)];
        }
        $user = $this->getUser();
        $paid = $loyalty->payOrders($this->cafe(), $in, $user instanceof \App\Entity\User ? $user : null, fn () => $service->payAway($this->cafe(), $in->ints('orders'), $in->strings('orderRefs'), $payments, $in->string('payRef', null, 40), (bool) $in->bool('handed', false)));

        return $this->json(['orders' => array_map($this->presenter->order(...), $paid), 'paidTotal' => array_sum(array_map(static fn (TableOrder $o) => $o->getDue(), $paid))]);
    }

    /** Confiée à un livreur : { courier } ; vide : elle n'est pas partie. */
    #[Route('/{id}/depart', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function depart(int $id, Request $request, ExpressOrders $service): JsonResponse
    {
        $order = $this->own(TableOrder::class, $id);
        $service->depart($order, Payload::fromRequest($request)->string('courier', null, 60));

        return $this->json($this->presenter->order($order));
    }

    /** @return list<array<string, mixed>> articles demandés */
    private static function lines(Payload $in): array
    {
        $lines = [];
        foreach ($in->list('lines') as $l) {
            $lines[] = ['articleId' => (int) $l->int('articleId'), 'quantity' => (int) $l->int('quantity', 0), 'grams' => $l->int('grams'), 'options' => ArticleOptions::chosen($l), 'note' => $l->string('note', null, 120)];
        }

        return $lines;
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
    public function validate(int $id, Request $request, ExpressOrders $service, \App\Service\Menu\MenuParts $menus): JsonResponse
    {
        $order = $this->own(TableOrder::class, $id);
        $quantities = [];
        foreach (Payload::fromRequest($request)->list('lines') as $l) {
            $quantities[(int) $l->int('id')] = (int) $l->int('quantity', 0);
        }
        $service->validate($order, $this->account(), $quantities);

        return $this->json($this->presenter->order($order) + ['stockWarnings' => $this->stockWarnings($order, $menus)]);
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

    /** Portée à table, l'addition reste ouverte : { delivered?: true }. false : appui par erreur. */
    #[Route('/{id}/delivered', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function delivered(int $id, Request $request, ExpressOrders $service): JsonResponse
    {
        $order = $this->own(TableOrder::class, $id);
        $service->deliver($order, (bool) Payload::fromRequest($request)->bool('delivered', true));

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

    /** Un plat retiré (motif obligatoire) : { quantity?, reason }. Un employé : dans les 5 minutes, si le plat n'est pas prêt. */
    #[Route('/{id}/lines/{line}/remove', methods: ['POST'], requirements: ['id' => '\d+', 'line' => '\d+'])]
    public function removeLine(int $id, int $line, Request $request, ExpressOrders $service): JsonResponse
    {
        $order = $this->own(TableOrder::class, $id);
        $in = Payload::fromRequest($request);
        $service->removeDish($order, $line, (int) $in->int('quantity', 1), $in->string('reason', null, 200), $this->account(), $this->isGranted('ROLE_MANAGER'));

        return $this->json($this->presenter->order($order));
    }

    /**
     * Écran cuisine et bar : ?station=kitchen|bar (vide : les deux), la commande la plus ancienne d'abord.
     * ?till=1 : avec les tickets de caisse passés au bar ou en cuisine (une application pas encore à jour ne sait pas les cocher).
     */
    #[Route('/kitchen', methods: ['GET'])]
    public function kitchen(Request $request, ExpressOrders $service, \App\Service\Register\TillPreparation $till): JsonResponse
    {
        $station = $this->station($request->query->get('station'));

        $list = array_map(fn (TableOrder $o) => $this->presenter->kitchenOrder($o, $station), $service->toPrepare($this->cafe(), $station));
        foreach ('1' === $request->query->get('till') ? $till->waiting($this->cafe(), $station) : [] as $t) {
            // Avant la première commande arrivée après lui, sans changer l'ordre des commandes
            $at = 0;
            while (isset($list[$at]) && new \DateTimeImmutable($list[$at]['validatedAt'] ?? 'now') <= $till::sentAt($t)) {
                ++$at;
            }
            array_splice($list, $at, 0, [$till::view($t, $station)]);
        }

        return $this->json($list);
    }

    /** « C'est prêt » : { station?: kitchen|bar, line?: id, ready?: true }. Sans station : tout. false : appui par erreur. */
    #[Route('/{id}/ready', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function ready(int $id, Request $request, ExpressOrders $service): JsonResponse
    {
        $order = $this->own(TableOrder::class, $id);
        $in = Payload::fromRequest($request);
        $asked = $in->string('station');
        $station = $this->station($asked);
        if (null === $station && null !== $asked && '' !== $asked) {
            throw new BusinessRuleException(['Lieu de préparation inconnu.']);
        }
        $service->markReady($order, $station, (bool) $in->bool('ready', true), $in->int('line'));

        return $this->json($this->presenter->order($order));
    }

    /** Bon de préparation à imprimer (80 mm), sans prix : ?station=kitchen|bar. */
    #[Route('/{id}/kitchen-ticket', methods: ['GET'], requirements: ['id' => '\d+'])]
    public function kitchenTicket(int $id, Request $request): Response
    {
        $order = $this->own(TableOrder::class, $id);
        if (null === $order->getTicketNumber()) {
            throw $this->createNotFoundException();
        }
        $station = $this->station($request->query->get('station'));

        return $this->render('orders/kitchen_ticket.html.twig', ['words' => \App\Service\Trade\Lexicon::for($this->cafe()->getBusinessType()), 'order' => $this->presenter->kitchenOrder($order, $station), 'station' => $station, 'validatedAt' => $order->getValidatedAt()]);
    }

    private function station(mixed $value): ?string
    {
        return \in_array($value, [ArticleOptions::KITCHEN, ArticleOptions::BAR], true) ? $value : null;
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
    public function ticket(int $id, \App\Service\Fiscal\FiscalJournal $journal): Response
    {
        $order = $this->own(TableOrder::class, $id);
        if (null === $order->getTicketNumber()) {
            throw $this->createNotFoundException();
        }

        return $this->render('orders/ticket.html.twig', ['order' => $order, 'cafe' => $order->getCafe(), 'ticket' => $this->presenter->ticket($order),
            'paid' => $journal::isSold($order) ? $journal::payments($order) : [], 'methods' => \App\Entity\RegisterTicket::LABELS + ['unpaid' => 'impayé', 'partner' => 'facturé au partenaire'], 'hash' => $journal->shortHash($order->getCafe(), $journal::table($order))]);
    }

    private function account(): ?User
    {
        $user = $this->getUser();

        return $user instanceof User ? $user : null;
    }

    /** @return iterable<\App\Entity\Article> articles de la commande, et ceux choisis dans un menu */
    private function sold(TableOrder $order, \App\Service\Menu\MenuParts $menus): iterable
    {
        foreach ($order->getLines() as $line) {
            if (null !== $line->getArticle()) {
                yield $line->getArticle();
            }
            yield from $menus->linked($order->getCafe(), array_column($line->getParts(), 'articleId'));
        }
    }

    /** @return list<string> produits que la commande a fait passer sous zéro */
    private function stockWarnings(TableOrder $order, \App\Service\Menu\MenuParts $menus): array
    {
        $products = [];
        foreach ($this->sold($order, $menus) as $article) {
            foreach ($article->getRecipe() as $recipe) {
                $product = $recipe->getProduct();
                if ($product->getQuantity() < 0) {
                    $products[$product->getName()] = sprintf('« %s » : stock insuffisant, le stock passe sous zéro. Saisissez la facture d\'achat ou corrigez le stock.', $product->getName());
                }
            }
        }

        return array_values($products);
    }
}
