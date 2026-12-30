<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\DiningTable;
use App\Entity\User;
use App\Exception\BusinessRuleException;
use App\Repository\DiningTableRepository;
use App\Repository\TableOrderRepository;
use App\Service\Loyalty\Loyalty;
use App\Service\Room\RoomPlan;
use Endroid\QrCode\Builder\Builder;
use Endroid\QrCode\Writer\PngWriter;
use Symfony\Component\DependencyInjection\Attribute\Autowire;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\HttpFoundation\Response;
use Symfony\Component\Routing\Attribute\Route;

/**
 * Tables de la salle (commande express) : nombre de tables, plan de salle et QR codes à imprimer.
 */
#[Route('/api/tables')]
final class TableController extends ApiController
{
    /** Nombre de tables au plus */
    public const MAX_TABLES = RoomPlan::MAX_TABLES;

    private RoomPlan $room;
    private \App\Service\Room\TableServers $tableServers;
    private \App\Service\Room\FloorPlanReading $reading;

    #[\Symfony\Contracts\Service\Attribute\Required]
    public function setRoom(RoomPlan $room, \App\Service\Room\FloorPlanReading $reading, \App\Service\Room\TableServers $tableServers): void
    {
        $this->tableServers = $tableServers;
        $this->room = $room;
        $this->reading = $reading;
    }

    /** Addition de la table : commandes acceptées pas encore réglées, articles regroupés, total. */
    #[Route('/{id}/bill', methods: ['GET'], requirements: ['id' => '\d+'])]
    public function bill(int $id, \App\Service\Orders\ExpressOrders $service): JsonResponse
    {
        $table = $this->own(\App\Entity\DiningTable::class, $id);

        return $this->json($this->billView($table, $service->openBill($table), $service->guests($table)));
    }

    /**
     * Règlement de l'addition : { payments: [{ method: "cash"|"card"|"d17", amount }] }.
     * Plusieurs parts : addition partagée (chacun paie sa part, avec son moyen).
     * loyalty: { phone, name?, gift?: { orderId, lineId } } : carte de fidélité du client.
     * Avec orders: [id] ou orderRefs: [référence], seulement ces commandes ; payRef : le même envoi n'encaisse qu'une fois.
     */
    #[Route('/{id}/bill', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function payBill(int $id, Request $request, \App\Service\Orders\ExpressOrders $service, Loyalty $loyalty): JsonResponse
    {
        $table = $this->own(\App\Entity\DiningTable::class, $id);
        $payments = [];
        $in = Payload::fromRequest($request);
        foreach ($in->list('payments') as $p) {
            $payments[] = ['method' => (string) $p->string('method', 'cash', 6), 'amount' => (int) $p->positiveInt('amount', 0)];
        }
        $ids = $in->ints('orders');
        $refs = $in->strings('orderRefs');
        $paid = $loyalty->payOrders($this->cafe(), $in, $this->account(), fn () => [] === $ids && [] === $refs ? $service->payBill($table, $payments) : $service->payOrders($table, $ids, $refs, $payments, $in->string('payRef', null, 40)));

        return $this->json($this->billView($table, []) + ['paidTotal' => array_sum(array_map(static fn ($o) => $o->getDue(), $paid))]);
    }

    /**
     * Quelques plats réglés à part : { lines: [{ id, quantity }], payments: [{ method, amount }], billTotal }.
     * billTotal : total de l'addition affiché ; s'il a changé, rien n'est encaissé. Rend l'addition qui reste.
     */
    #[Route('/{id}/bill/dishes', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function payDishes(int $id, Request $request, \App\Service\Orders\ExpressOrders $service, Loyalty $loyalty): JsonResponse
    {
        $table = $this->own(DiningTable::class, $id);
        $in = Payload::fromRequest($request);
        $quantities = $payments = [];
        foreach ($in->list('lines') as $l) {
            $quantities[(int) $l->int('id')] = (int) $l->int('quantity', 0);
        }
        foreach ($in->list('payments') as $p) {
            $payments[] = ['method' => (string) $p->string('method', 'cash', 6), 'amount' => (int) $p->positiveInt('amount', 0)];
        }
        $paid = $loyalty->payOrders($this->cafe(), $in, $this->account(), fn () => $service->payDishes($table, $quantities, $payments, (int) $in->int('billTotal', -1)));

        return $this->json($this->billView($table, $service->openBill($table), $service->guests($table)) + [
            'paidTotal' => array_sum(array_map(static fn ($o) => $o->getDue(), $paid)),
            'paidOrders' => array_map(static fn ($o) => ['id' => $o->getId(), 'ticketNumber' => $o->getTicketNumber()], $paid),
        ]);
    }

    /** Clients installés à la table : { guests } ; vide : pas compté. */
    #[Route('/{id}/guests', methods: ['PUT'], requirements: ['id' => '\d+'])]
    public function guests(int $id, Request $request, \App\Service\Orders\ExpressOrders $service): JsonResponse
    {
        $table = $this->own(DiningTable::class, $id);
        $service->setGuests($table, Payload::fromRequest($request)->int('guests'));

        return $this->json(['tableId' => $table->getId(), 'guests' => $service->guests($table)]);
    }

    /** Les clients changent de table : { toTableId }. Commandes en cours et addition suivent. */
    #[Route('/{id}/move', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function move(int $id, Request $request, \App\Service\Orders\ExpressOrders $service): JsonResponse
    {
        $from = $this->own(DiningTable::class, $id);
        $to = $this->own(DiningTable::class, (int) Payload::fromRequest($request)->int('toTableId'));
        $user = $this->getUser();
        $service->move($from, $to, $user instanceof \App\Entity\User ? $user : null);

        return $this->json($this->billView($to, $service->openBill($to), $service->guests($to)));
    }

    /** @param list<\App\Entity\TableOrder> $orders */
    private function billView(\App\Entity\DiningTable $table, array $orders, ?int $guests = null): array
    {
        $lines = [];
        foreach ($orders as $o) {
            foreach ($o->getLines() as $l) {
                $key = $l->getLabel().'|'.$l->getUnitPrice().'|'.$l->getDetail();
                $lines[$key] ??= ['label' => $l->getLabel(), 'detail' => $l->getDetail(), 'unitPrice' => $l->getUnitPrice(), 'quantity' => 0, 'amount' => 0];
                $lines[$key]['quantity'] += $l->getQuantity();
                $lines[$key]['amount'] += $l->getAmount();
            }
        }

        return [
            'tableId' => $table->getId(),
            'table' => $table->getDisplayName(),
            'orders' => array_map($this->presenter->order(...), $orders),
            'lines' => array_values($lines),
            'guests' => $guests,
            'discount' => array_sum(array_map(static fn ($o) => $o->getDiscount(), $orders)),
            // Facturé au mois au partenaire : le client ne le paie pas
            'partnerBilled' => array_sum(array_map(static fn ($o) => $o->getNet() - $o->getDue(), $orders)),
            'total' => array_sum(array_map(static fn ($o) => $o->getDue(), $orders)),
        ];
    }

    #[Route('', methods: ['GET'])]
    public function list(DiningTableRepository $tables, TableOrderRepository $orders, #[Autowire(env: 'PUBLIC_BASE_URL')] string $baseUrl): JsonResponse
    {
        return $this->json($this->payload($tables, $orders, $baseUrl));
    }

    /**
     * Nombre de tables, matricule fiscal et emplacement : { count?, taxId?, location?: { latitude, longitude } | null }.
     * Avec un emplacement, le client ne peut commander que sur place.
     * Plus de tables : les nouvelles prennent les numéros suivants ; moins : les dernières sont retirées,
     * leur QR code ne prend plus de commande (il revient si on en remet).
     */
    #[Route('', methods: ['PUT'])]
    public function setCount(Request $request, DiningTableRepository $tables, TableOrderRepository $orders, #[Autowire(env: 'PUBLIC_BASE_URL')] string $baseUrl): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $cafe = $this->cafe();
        if ($in->has('taxId')) {
            $cafe->setTaxId($in->string('taxId', null, 30));
        }
        if ($in->has('location')) {
            $location = $in->position('location');
            $cafe->setLocation($location['latitude'] ?? null, $location['longitude'] ?? null);
        }
        if ($in->has('count')) {
            $count = (int) $in->positiveInt('count', 0);
            if ($count < 0 || $count > self::MAX_TABLES) {
                throw new BusinessRuleException([sprintf('Nombre de tables attendu : de 0 à %d.', self::MAX_TABLES)]);
            }
            $this->em->wrapInTransaction(function () use ($cafe, $tables, $count): void {
                $this->room->lockPlan($cafe);
                $byNumber = [];
                foreach ($tables->allFor($cafe) as $table) {
                    $byNumber[$table->getNumber()] = $table;
                }
                $active = array_filter($byNumber, static fn (DiningTable $t) => $t->isActive());
                // Moins de tables : les plus grands numéros partent ; plus : les numéros manquants reviennent ou sont créés
                krsort($active);
                foreach (\array_slice($active, 0, max(0, \count($active) - $count)) as $table) {
                    $this->room->retire($table);
                }
                for ($n = 1, $missing = $count - \count($active); $missing > 0; ++$n) {
                    if (!isset($active[$n])) {
                        isset($byNumber[$n]) ? $byNumber[$n]->setActive(true)->setBlocked(false) : $this->em->persist(new DiningTable($cafe, $n));
                        --$missing;
                    }
                }
            });
        }
        $this->em->flush();

        return $this->json($this->payload($tables, $orders, $baseUrl));
    }

    /**
     * Plan de salle : { tables: [{ id, x, y, label? }] }, x et y de 0 à PLAN_SIZE - 1 (null : pas placée).
     * Deux tables ne peuvent pas être au même endroit. Sert aux petites corrections (nom, places) ; le plan entier s'enregistre par /plan.
     */
    #[Route('/layout', methods: ['PUT'])]
    public function layout(Request $request, DiningTableRepository $tables, TableOrderRepository $orders, #[Autowire(env: 'PUBLIC_BASE_URL')] string $baseUrl): JsonResponse
    {
        foreach (Payload::fromRequest($request)->list('tables') as $t) {
            $table = $this->own(DiningTable::class, $t->int('id'));
            $x = $t->float('x');
            $y = $t->float('y');
            RoomPlan::assertInside($x, $y);
            $table->placeAt($x, $y);
            if ($t->has('label')) {
                $table->setLabel($t->string('label', null, 40));
            }
            if ($t->has('seats')) {
                $seats = $t->int('seats');
                if (null !== $seats && ($seats < 0 || $seats > 99)) {
                    throw new BusinessRuleException(['Nombre de places : de 1 à 99 (0 pour ne pas l\'indiquer).']);
                }
                $table->setSeats($seats);
            }
        }
        RoomPlan::assertApart($tables->activeFor($this->cafe()));
        $this->em->flush();

        return $this->json($this->payload($tables, $orders, $baseUrl));
    }

    /** Plan entier : tables ajoutées, déplacées, renumérotées ou retirées, et repères (voir RoomPlan::save). */
    #[Route('/plan', methods: ['PUT'])]
    public function plan(Request $request, DiningTableRepository $tables, TableOrderRepository $orders, #[Autowire(env: 'PUBLIC_BASE_URL')] string $baseUrl): JsonResponse
    {
        $this->room->save($this->cafe(), Payload::fromRequest($request));

        return $this->json($this->payload($tables, $orders, $baseUrl));
    }

    /** Mise en place : quelle table pour quel serveur, à chaque service (voir RoomPlan::assign). */
    #[Route('/servers', methods: ['PUT'])]
    public function servers(Request $request, DiningTableRepository $tables, TableOrderRepository $orders, #[Autowire(env: 'PUBLIC_BASE_URL')] string $baseUrl): JsonResponse
    {
        $this->room->assign($this->cafe(), Payload::fromRequest($request));

        return $this->json($this->payload($tables, $orders, $baseUrl));
    }

    /** Table bloquée ou débloquée : { blocked }. Ses réservations déjà prises restent. */
    #[Route('/{id}/block', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function block(int $id, Request $request, DiningTableRepository $tables, TableOrderRepository $orders, #[Autowire(env: 'PUBLIC_BASE_URL')] string $baseUrl): JsonResponse
    {
        $this->own(DiningTable::class, $id)->setBlocked((bool) Payload::fromRequest($request)->bool('blocked', true));
        $this->em->flush();

        return $this->json($this->payload($tables, $orders, $baseUrl));
    }

    /** QR code perdu ou copié : un nouveau jeton, l'ancien QR code ne prend plus de commande. */
    #[Route('/{id}/regenerate', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function regenerate(int $id, DiningTableRepository $tables, TableOrderRepository $orders, #[Autowire(env: 'PUBLIC_BASE_URL')] string $baseUrl): JsonResponse
    {
        $this->own(DiningTable::class, $id)->regenerateToken();
        $this->em->flush();

        return $this->json($this->payload($tables, $orders, $baseUrl));
    }

    #[Route('/{id}/qr', methods: ['GET'], requirements: ['id' => '\d+'])]
    public function qr(int $id, #[Autowire(env: 'PUBLIC_BASE_URL')] string $baseUrl): Response
    {
        $table = $this->own(DiningTable::class, $id);

        return new Response(self::qrPng($this->tableUrl($table, $baseUrl)), 200, [
            'Content-Type' => 'image/png',
            'Content-Disposition' => sprintf('attachment; filename="table-%d-qr.png"', $table->getNumber()),
        ]);
    }

    /** Planche à imprimer : un chevalet par table, avec le nom de l'établissement, la table et son QR code. */
    #[Route('/qr-sheet', methods: ['GET'])]
    public function sheet(DiningTableRepository $tables, #[Autowire(env: 'PUBLIC_BASE_URL')] string $baseUrl): Response
    {
        $cards = [];
        foreach ($tables->activeFor($this->cafe()) as $table) {
            $cards[] = ['name' => $table->getDisplayName(), 'qr' => 'data:image/png;base64,'.base64_encode(self::qrPng($this->tableUrl($table, $baseUrl)))];
        }

        return $this->render('orders/qr_sheet.html.twig', ['cafe' => $this->cafe(), 'cards' => $cards]);
    }

    private static function qrPng(string $url): string
    {
        return (new Builder(writer: new PngWriter(), data: $url, size: 480, margin: 16))->build()->getString();
    }

    private function tableUrl(DiningTable $table, string $baseUrl): string
    {
        return rtrim($baseUrl, '/').$this->generateUrl('table_menu', ['token' => $table->getToken()]);
    }

    /** @return array<string, mixed> */
    private function payload(DiningTableRepository $tables, TableOrderRepository $orders, string $baseUrl): array
    {
        $cafe = $this->cafe();
        $pending = $orders->pendingCountByTable($cafe);
        $booked = $this->nextReservations($cafe);
        $upcoming = [];
        foreach ($this->room->upcoming($cafe) as $r) {
            $upcoming += array_fill_keys($r->getTableIds(), true);
        }
        $list = [];
        $active = $tables->activeFor($cafe);
        $services = $this->isGranted('ROLE_MANAGER') ? $this->tableServers->services($cafe, $active) : [];
        foreach ($active as $table) {
            $server = $this->tableServers->at($table);
            $list[] = [
                'id' => $table->getId(),
                'number' => $table->getNumber(),
                'label' => $table->getLabel(),
                'name' => $table->getDisplayName(),
                'plan' => $table->getPlan(),
                'x' => $table->getPlanX(),
                'y' => $table->getPlanY(),
                'url' => $this->tableUrl($table, $baseUrl),
                'pendingOrders' => $pending[$table->getId()] ?? 0,
                'seats' => $table->getSeats(),
                'shape' => $table->getShape(),
                'rotated' => $table->isRotated(),
                'online' => $table->isOnline(),
                'blocked' => $table->isBlocked(),
                'serverId' => $server?->getId(),
                'server' => $server?->getName(),
                // Une réservation en cours ou à venir : la table ne peut pas être retirée
                'booked' => isset($upcoming[$table->getId()]),
                // Prochaine réservation du jour sur cette table : « réservée à 20:00 » sur le plan de salle
                'reservation' => $booked[$table->getId()] ?? null,
            ];
        }

        return ['count' => \count($list), 'planSize' => DiningTable::PLAN_SIZE, 'plans' => $cafe->getFloorPlans(), 'landmarks' => $cafe->getFloorLandmarks(),
            // Ce que le plan permet ici : réserver une table, la laisser choisir au client, lire une photo du plan
            'reservations' => $cafe->hasFeature(\App\Enum\Feature::Reservations), 'chooseTable' => $cafe->getReservationSettings()['chooseTable'],
            'canReadPlan' => null !== $this->reading->reader($cafe), 'readingsLeft' => null !== $this->reading->reader($cafe) ? $this->reading->leftThisMonth($cafe) : 0,
            // Pour le gérant : à qui donner les tables à chaque service (services), et maintenant (servers)
            'services' => $services, 'servers' => \App\Service\Room\TableServers::choices($services, array_column($list, 'serverId')),
            'taxId' => $cafe->getTaxId(),
            'location' => $cafe->hasLocation() ? ['latitude' => $cafe->getLatitude(), 'longitude' => $cafe->getLongitude()] : null,
            'orderRadius' => \App\Service\Orders\ExpressOrders::ORDER_RADIUS, 'tables' => $list];
    }

    /**
     * Prochaine réservation (confirmée ou client arrivé) de chaque table, d'ici la fin de la nuit.
     *
     * @return array<int, array{name: string, at: string, partySize: int, now: bool}>
     */
    private function nextReservations(\App\Entity\Cafe $cafe): array
    {
        if (!$cafe->hasFeature(\App\Enum\Feature::Reservations)) {
            return [];
        }
        $now = \App\Service\Reservations\Reservations::now();
        $until = $now->setTime(6, 0)->modify($now->format('H') < '06' ? '+0 day' : '+1 day');
        $rows = $this->em->createQuery('SELECT r FROM App\Entity\Reservation r WHERE r.cafe = :cafe AND r.diningTable IS NOT NULL AND r.status IN (:statuses) AND r.startsAt >= :since AND r.startsAt < :until ORDER BY r.startsAt ASC')
            ->setParameters(['cafe' => $cafe, 'statuses' => [\App\Entity\Reservation::CONFIRMED, \App\Entity\Reservation::ARRIVED], 'since' => $now->modify('-12 hours'), 'until' => $until])->getResult();
        $out = [];
        foreach ($rows as $r) {
            if ($r->getEndsAt() <= $now) {
                continue;
            }
            $booking = [
                'name' => $r->getCustomerName(), 'at' => $r->getStartsAt()->format('H:i'), 'partySize' => $r->getPartySize(),
                // Table à garder libre maintenant : client installé, ou arrivée dans moins de 30 minutes
                'now' => \App\Entity\Reservation::ARRIVED === $r->getStatus() || $r->getStartsAt() <= $now->modify(sprintf('+%d minutes', \App\Service\Reservations\Reservations::HOLD_BEFORE)),
            ];
            // Tables réunies pour un groupe : toutes sont réservées, pas seulement la principale
            foreach ($r->getTableIds() as $id) {
                $out[$id] ??= $booking;
            }
        }

        return $out;
    }

    private function account(): ?User
    {
        $user = $this->getUser();

        return $user instanceof User ? $user : null;
    }
}
