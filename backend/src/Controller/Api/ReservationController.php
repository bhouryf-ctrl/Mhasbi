<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\DiningTable;
use App\Entity\Reservation;
use App\Entity\User;
use App\Exception\BusinessRuleException;
use App\Service\Orders\ExpressOrders;
use App\Service\Reservations\Reservations;
use Symfony\Component\DependencyInjection\Attribute\Autowire;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\Routing\Attribute\Route;

/**
 * Réservations : demandes de la carte en ligne à confirmer, réservations saisies par l'équipe, table attribuée.
 * Toute l'équipe voit le carnet et note l'arrivée des clients ; le reste est pour le gérant et le propriétaire.
 */
#[Route('/api/reservations')]
final class ReservationController extends ApiController
{
    /** Carnet du jour : ?date=AAAA-MM-JJ (aujourd'hui par défaut), demandes à confirmer, tables, réglages */
    #[Route('', methods: ['GET'])]
    public function list(Request $request, Reservations $reservations, ExpressOrders $orders, #[Autowire(env: 'PUBLIC_BASE_URL')] string $baseUrl): JsonResponse
    {
        $date = \DateTimeImmutable::createFromFormat('!Y-m-d', (string) $request->query->get('date', '')) ?: Reservations::now()->setTime(0, 0);
        $cafe = $this->cafe();
        $reservations->expireStale($cafe);
        $day = $reservations->forDay($cafe, $date);
        $pending = $reservations->pending($cafe);
        $reminders = $this->isGranted('ROLE_MANAGER') ? $reservations->remindersDue($cafe) : [];
        $customers = $reservations->customers($cafe, [...$day, ...$pending, ...$reminders]);
        $view = fn (Reservation $r) => $this->view($r, $baseUrl, $customers);
        $tables = $this->em->getRepository(DiningTable::class)->findBy(['cafe' => $cafe, 'active' => true], ['number' => 'ASC']);
        $held = $reservations->heldTables($cafe);
        $busy = $orders->busyTables($cafe);
        $settings = $cafe->getReservationSettings();

        return $this->json([
            'date' => $date->format('Y-m-d'),
            'reservations' => array_map($view, $day),
            'pending' => array_map($view, $pending),
            // Rappels à envoyer : réservations confirmées des 3 prochaines heures
            'reminders' => array_map($view, $reminders),
            'totals' => [
                'count' => \count(array_filter($day, static fn (Reservation $r) => $r->holdsTable())),
                'people' => array_sum(array_map(static fn (Reservation $r) => $r->holdsTable() ? $r->getPartySize() : 0, $day)),
            ],
            'tables' => array_map(static fn (DiningTable $t) => [
                'id' => $t->getId(), 'name' => $t->getDisplayName(), 'seats' => $t->getSeats(),
                'x' => $t->getPlanX(), 'y' => $t->getPlanY(),
                // Commande en cours : la table est occupée, même sans réservation
                'busy' => isset($busy[$t->getId()]),
                'heldBy' => isset($held[$t->getId()]) ? $held[$t->getId()]->getCustomerName() : null,
                'heldAt' => isset($held[$t->getId()]) ? $held[$t->getId()]->getStartsAt()->format('H:i') : null,
            ], $tables),
            'settings' => $settings,
            'onlineUrl' => $cafe->hasFeature(\App\Enum\Feature::PublicMenu) && $settings['online'] ? rtrim($baseUrl, '/').'/menu/'.$cafe->getMenuToken().'/reserver' : null,
            'canManage' => $this->isGranted('ROLE_MANAGER'),
        ]);
    }

    /**
     * Toutes les réservations reçues, les plus récentes d'abord :
     * ?from=AAAA-MM-JJ&to=AAAA-MM-JJ (jour de la réservation ; 60 jours en arrière à 60 jours devant par défaut), ?status=, ?q= (nom ou téléphone)
     */
    #[Route('/all', methods: ['GET'])]
    public function all(Request $request, Reservations $reservations, #[Autowire(env: 'PUBLIC_BASE_URL')] string $baseUrl): JsonResponse
    {
        $cafe = $this->cafe();
        $reservations->expireStale($cafe);
        $today = Reservations::now()->setTime(0, 0);
        $from = \DateTimeImmutable::createFromFormat('!Y-m-d', (string) $request->query->get('from', '')) ?: $today->modify('-60 days');
        $to = \DateTimeImmutable::createFromFormat('!Y-m-d', (string) $request->query->get('to', '')) ?: $today->modify('+60 days');
        $qb = $this->em->createQueryBuilder()->select('r')->from(Reservation::class, 'r')
            ->where('r.cafe = :cafe AND r.startsAt >= :from AND r.startsAt < :to')
            ->setParameter('cafe', $cafe)->setParameter('from', $from)->setParameter('to', $to->modify('+1 day'))
            ->orderBy('r.createdAt', 'DESC')->addOrderBy('r.id', 'DESC')->setMaxResults(500);
        $status = (string) $request->query->get('status', '');
        if (isset(Reservation::LABELS[$status])) {
            $qb->andWhere('r.status = :status')->setParameter('status', $status);
        }
        $q = trim((string) $request->query->get('q', ''));
        if ('' !== $q) {
            $qb->andWhere('LOWER(r.customerName) LIKE :q OR r.phone LIKE :q')->setParameter('q', '%'.mb_strtolower($q).'%');
        }
        /** @var list<Reservation> $list */
        $list = $qb->getQuery()->getResult();
        $customers = $reservations->customers($cafe, $list);

        return $this->json([
            'from' => $from->format('Y-m-d'),
            'to' => $to->format('Y-m-d'),
            'reservations' => array_map(fn (Reservation $r) => $this->view($r, $baseUrl, $customers) + ['createdAt' => $r->getCreatedAt()->format('Y-m-d\TH:i')], $list),
            'statuses' => array_map(static fn ($k, $l) => ['value' => $k, 'label' => $l], array_keys(Reservation::LABELS), Reservation::LABELS),
        ]);
    }

    /** Statistiques des réservations : ?days=30 (7 à 365) jours passés, plus les 7 jours à venir */
    #[Route('/stats', methods: ['GET'])]
    public function stats(Request $request, Reservations $reservations): JsonResponse
    {
        $cafe = $this->cafe();
        $reservations->expireStale($cafe);
        $days = max(7, min(365, (int) $request->query->get('days', 30)));
        $now = Reservations::now();
        $today = $now->setTime(0, 0);
        $from = $today->modify(sprintf('-%d days', $days - 1));
        /** @var list<Reservation> $past */
        $past = $this->em->createQuery('SELECT r FROM App\Entity\Reservation r WHERE r.cafe = :cafe AND r.startsAt >= :from AND r.startsAt < :to')
            ->setParameters(['cafe' => $cafe, 'from' => $from, 'to' => $today->modify('+1 day')])->getResult();
        /** @var list<Reservation> $coming */
        $coming = $this->em->createQuery('SELECT r FROM App\Entity\Reservation r WHERE r.cafe = :cafe AND r.startsAt >= :from AND r.startsAt < :to')
            ->setParameters(['cafe' => $cafe, 'from' => $today->modify('+1 day'), 'to' => $today->modify('+8 days')])->getResult();

        $byStatus = array_fill_keys(array_keys(Reservation::LABELS), 0);
        $perDay = [];
        for ($d = $from; $d <= $today; $d = $d->modify('+1 day')) {
            $perDay[$d->format('Y-m-d')] = ['date' => $d->format('Y-m-d'), 'count' => 0, 'people' => 0];
        }
        $weekdays = array_fill(1, 7, 0);
        $hours = [];
        $online = 0;
        $people = 0;
        $served = 0;
        foreach ($past as $r) {
            ++$byStatus[$r->getStatus()];
            if ('online' === $r->getSource()) {
                ++$online;
            }
            $kept = !\in_array($r->getStatus(), [Reservation::REFUSED, Reservation::CANCELLED], true);
            if (!$kept) {
                continue;
            }
            $key = $r->getStartsAt()->format('Y-m-d');
            ++$perDay[$key]['count'];
            $perDay[$key]['people'] += $r->getPartySize();
            ++$weekdays[(int) $r->getStartsAt()->format('N')];
            $h = (int) $r->getStartsAt()->format('G');
            $hours[$h] = ($hours[$h] ?? 0) + 1;
            $people += $r->getPartySize();
            if (\in_array($r->getStatus(), [Reservation::ARRIVED, Reservation::LEFT], true)) {
                $served += max($r->getArrivedGuests(), 1);
            }
        }
        ksort($hours);
        $total = \count($past);
        $came = $byStatus[Reservation::ARRIVED] + $byStatus[Reservation::LEFT];
        $expected = $came + $byStatus[Reservation::NO_SHOW];
        $names = [1 => 'Lundi', 2 => 'Mardi', 3 => 'Mercredi', 4 => 'Jeudi', 5 => 'Vendredi', 6 => 'Samedi', 7 => 'Dimanche'];
        $kept = array_filter($coming, static fn (Reservation $r) => $r->holdsTable());

        return $this->json([
            'days' => $days,
            'from' => $from->format('Y-m-d'),
            'total' => $total,
            'online' => $online,
            'people' => $people,
            'served' => $served,
            'averageParty' => $total > 0 && $people > 0 ? round($people / max(1, $total - $byStatus[Reservation::REFUSED] - $byStatus[Reservation::CANCELLED]), 1) : 0,
            // Part des clients attendus (venus ou pas venus) qui ne sont pas venus
            'noShowRate' => $expected > 0 ? (int) round(100 * $byStatus[Reservation::NO_SHOW] / $expected) : 0,
            'byStatus' => array_map(static fn ($k, $n) => ['status' => $k, 'label' => Reservation::LABELS[$k], 'count' => $n], array_keys($byStatus), $byStatus),
            'perDay' => array_values($perDay),
            'weekdays' => array_map(static fn ($d, $n) => ['day' => $names[$d], 'count' => $n], array_keys($weekdays), $weekdays),
            'hours' => array_map(static fn ($h, $n) => ['hour' => sprintf('%02dh', $h), 'count' => $n], array_keys($hours), $hours),
            'next7Days' => ['count' => \count($kept), 'people' => array_sum(array_map(static fn (Reservation $r) => $r->getPartySize(), $kept))],
        ]);
    }

    /**
     * La salle à une heure : ?at=AAAA-MM-JJTHH:MM (maintenant par défaut). Chaque table est libre, à confirmer,
     * réservée, occupée (client arrivé) ou bloquée, pour quelqu'un qui arriverait à cette heure.
     */
    #[Route('/room', methods: ['GET'])]
    public function room(Request $request, Reservations $reservations, ExpressOrders $orders, #[Autowire(env: 'PUBLIC_BASE_URL')] string $baseUrl): JsonResponse
    {
        $cafe = $this->cafe();
        $reservations->expireStale($cafe);
        $asked = Reservations::parse((string) $request->query->get('at', ''));
        $at = $asked ?? Reservations::now();
        // Une commande en cours occupe la table maintenant ; elle ne dit rien d'une heure choisie
        $busy = null === $asked ? $orders->busyTables($cafe) : [];
        $held = $reservations->holdersAt($cafe, $at);
        $customers = $reservations->customers($cafe, array_values($held));
        $tables = [];
        foreach ($this->em->getRepository(DiningTable::class)->findBy(['cafe' => $cafe, 'active' => true], ['number' => 'ASC']) as $t) {
            $r = $held[$t->getId()] ?? null;
            $tables[] = \App\Service\Room\RoomPlan::shapeJson($t) + [
                'blocked' => $t->isBlocked(),
                'state' => match (true) {
                    null !== $r => $r->getStatus(),
                    isset($busy[$t->getId()]) => 'arrived',
                    default => $t->isBlocked() ? 'blocked' : 'free',
                },
                'booking' => null === $r ? null : $this->view($r, $baseUrl, $customers),
            ];
        }
        $settings = $cafe->getReservationSettings();
        $pending = $reservations->pending($cafe);

        return $this->json([
            'at' => $at->format('Y-m-d\TH:i'), 'now' => Reservations::now()->format('Y-m-d\TH:i'),
            'openFrom' => $settings['openFrom'], 'openTo' => $settings['openTo'],
            'tables' => $tables, 'plans' => $cafe->getFloorPlans(), 'landmarks' => $cafe->getFloorLandmarks(),
            'pending' => array_map(fn (Reservation $r) => $this->view($r, $baseUrl, $reservations->customers($cafe, $pending)), $pending),
            'canManage' => $this->isGranted('ROLE_MANAGER'),
        ]);
    }

    /** Saisie par l'équipe : { name, phone, partySize, startsAt: "AAAA-MM-JJTHH:MM", note?, tableId?, durationMinutes? } */
    #[Route('', methods: ['POST'])]
    public function create(Request $request, Reservations $reservations, #[Autowire(env: 'PUBLIC_BASE_URL')] string $baseUrl): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $r = $reservations->create($this->cafe(), $this->me(), (string) $in->string('name', '', 120), (string) $in->string('phone', '', 30), (int) $in->int('partySize', 0),
            Reservations::parse((string) $in->string('startsAt', '', 30)), $in->string('note', null, 400), $this->table($in), $in->has('durationMinutes') ? $in->int('durationMinutes') : null);

        return $this->json($this->view($r, $baseUrl) + ['warning' => $reservations->staffWarning($r)], 201);
    }

    #[Route('/{id}', methods: ['PUT'], requirements: ['id' => '\d+'])]
    public function update(int $id, Request $request, Reservations $reservations, #[Autowire(env: 'PUBLIC_BASE_URL')] string $baseUrl): JsonResponse
    {
        $r = $this->own(Reservation::class, $id);
        $in = Payload::fromRequest($request);
        $reservations->update($r, (string) $in->string('name', '', 120), (string) $in->string('phone', '', 30), (int) $in->int('partySize', 0),
            Reservations::parse((string) $in->string('startsAt', '', 30)), $in->string('note', null, 400), $this->table($in), $in->has('durationMinutes') ? $in->int('durationMinutes') : null);

        return $this->json($this->view($r, $baseUrl) + ['warning' => $reservations->staffWarning($r)]);
    }

    /** Confirmation d'une demande en ligne : { tableId? } */
    #[Route('/{id}/confirm', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function confirm(int $id, Request $request, Reservations $reservations, #[Autowire(env: 'PUBLIC_BASE_URL')] string $baseUrl): JsonResponse
    {
        $r = $this->own(Reservation::class, $id);
        $in = Payload::fromRequest($request);
        // Sans « tableId » : la table choisie par le client est gardée
        $reservations->confirm($r, $this->me(), $in->has('tableId') ? $this->table($in) : $r->getDiningTable());

        return $this->json($this->view($r, $baseUrl) + ['warning' => $reservations->staffWarning($r)]);
    }

    /** Table attribuée ou retirée : { tableId: id | null }, ou plusieurs tables réunies : { tableIds: [id, …] } */
    #[Route('/{id}/table', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function setTable(int $id, Request $request, Reservations $reservations, #[Autowire(env: 'PUBLIC_BASE_URL')] string $baseUrl): JsonResponse
    {
        $r = $this->own(Reservation::class, $id);
        $in = Payload::fromRequest($request);
        if ($in->has('tableIds')) {
            $tables = [];
            foreach ($in->ints('tableIds') as $tableId) {
                $table = $this->em->getRepository(DiningTable::class)->find($tableId);
                if (null === $table || $table->getCafe() !== $this->cafe() || !$table->isActive()) {
                    throw new BusinessRuleException(['Table introuvable.']);
                }
                $tables[] = $table;
            }
            $reservations->setTables($r, $tables);

            return $this->json($this->view($r, $baseUrl));
        }
        $reservations->setTable($r, $this->table($in));

        return $this->json($this->view($r, $baseUrl));
    }

    /** refuse | cancel | arrived | no-show : { reason? } */
    #[Route('/{id}/{action}', methods: ['POST'], requirements: ['id' => '\d+', 'action' => 'refuse|cancel|arrived|no-show|left'])]
    public function close(int $id, string $action, Request $request, Reservations $reservations, #[Autowire(env: 'PUBLIC_BASE_URL')] string $baseUrl): JsonResponse
    {
        if (!\in_array($action, ['arrived', 'left'], true)) {
            $this->denyAccessUnlessGranted('ROLE_MANAGER');
        }
        $r = $this->own(Reservation::class, $id);
        $status = ['refuse' => Reservation::REFUSED, 'cancel' => Reservation::CANCELLED, 'arrived' => Reservation::ARRIVED, 'no-show' => Reservation::NO_SHOW, 'left' => Reservation::LEFT][$action];
        $reservations->close($r, $this->me(), $status, Payload::fromRequest($request)->string('reason', null, 200));

        return $this->json($this->view($r, $baseUrl));
    }

    /** Entrée de personnes avec le QR code : { count? = 1 }, au plus les places restantes */
    #[Route('/{id}/admit', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function admit(int $id, Request $request, Reservations $reservations, #[Autowire(env: 'PUBLIC_BASE_URL')] string $baseUrl): JsonResponse
    {
        $r = $this->own(Reservation::class, $id);
        $reservations->admit($r, $this->me(), (int) Payload::fromRequest($request)->int('count', 1));

        return $this->json($this->view($r, $baseUrl));
    }

    /** Réglages : { online?, maxPartySize?, durationMinutes?, openFrom?, openTo?, daysAhead?, noticeMinutes? } */
    /**
     * Arrivée du client : il montre son QR code (ou dit son code), l'accueil le scanne et voit sa réservation.
     * ?code= le contenu du QR code (lien de suivi) ou le code d'arrivée à 8 caractères.
     */
    #[Route('/check-in', methods: ['GET'])]
    public function checkIn(Request $request, Reservations $reservations, #[Autowire(env: 'PUBLIC_BASE_URL')] string $baseUrl): JsonResponse
    {
        $cafe = $this->cafe();
        $r = $reservations->findByCode($cafe, (string) $request->query->get('code', ''))
            ?? throw new BusinessRuleException(['Aucune réservation de cet établissement ne correspond à ce code. Vérifiez le nom du client dans le carnet du jour.']);
        $tables = $this->em->getRepository(DiningTable::class)->findBy(['cafe' => $cafe, 'active' => true], ['number' => 'ASC']);

        return $this->json([
            'reservation' => $this->view($r, $baseUrl, $reservations->customers($cafe, [$r])),
            'warnings' => $reservations->checkInWarnings($r),
            'canArrive' => \in_array($r->getStatus(), [Reservation::PENDING, Reservation::CONFIRMED], true)
                || (Reservation::ARRIVED === $r->getStatus() && $r->getRemainingGuests() > 0),
            'canManage' => $this->isGranted('ROLE_MANAGER'),
            'tables' => array_map(static fn (DiningTable $t) => ['id' => $t->getId(), 'name' => $t->getDisplayName(), 'seats' => $t->getSeats()], $tables),
        ]);
    }

    /** Rappel envoyé au client (par WhatsApp ou SMS depuis le téléphone) : il sort de la liste « Rappels à envoyer » */
    #[Route('/{id}/reminded', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function reminded(int $id, Reservations $reservations, #[Autowire(env: 'PUBLIC_BASE_URL')] string $baseUrl): JsonResponse
    {
        $r = $this->own(Reservation::class, $id);
        $r->markReminded();
        $this->em->flush();

        return $this->json($this->view($r, $baseUrl, $reservations->customers($r->getCafe(), [$r])));
    }

    /** Fiche du client : ?phone= ; ses venues, ses absences et ses réservations dans l'établissement */
    #[Route('/customer', methods: ['GET'])]
    public function customer(Request $request, Reservations $reservations, #[Autowire(env: 'PUBLIC_BASE_URL')] string $baseUrl): JsonResponse
    {
        $cafe = $this->cafe();
        $list = $reservations->ofCustomer($cafe, (string) $request->query->get('phone', ''));
        $customers = $reservations->customers($cafe, $list);
        $summary = [] === $list ? ['visits' => 0, 'noShows' => 0, 'tag' => null] : ($customers[Reservations::normalizePhone($list[0]->getPhone())] ?? ['visits' => 0, 'noShows' => 0, 'tag' => null]);

        return $this->json($summary + [
            'name' => [] === $list ? null : $list[0]->getCustomerName(),
            'cancelled' => \count(array_filter($list, static fn (Reservation $r) => Reservation::CANCELLED === $r->getStatus())),
            'reservations' => array_map(fn (Reservation $r) => $this->view($r, $baseUrl, $customers), $list),
        ]);
    }

    #[Route('/settings', methods: ['PUT'])]
    public function settings(Request $request): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $s = [];
        if ($in->has('online')) {
            $s['online'] = (bool) $in->bool('online');
        }
        foreach (['maxPartySize' => [1, 60], 'durationMinutes' => [15, 600], 'daysAhead' => [1, 365], 'noticeMinutes' => [0, 2880], 'maxCovers' => [0, 1000]] as $key => [$min, $max]) {
            if ($in->has($key)) {
                $v = (int) $in->int($key);
                if ($v < $min || $v > $max) {
                    throw new BusinessRuleException([sprintf('Valeur attendue de %d à %d.', $min, $max)]);
                }
                $s[$key] = $v;
            }
        }
        foreach (['openFrom', 'openTo'] as $key) {
            if ($in->has($key)) {
                $v = (string) $in->string($key, '', 5);
                if (1 !== preg_match('/^([01]\d|2[0-3]):[0-5]\d$/', $v)) {
                    throw new BusinessRuleException(['Heure attendue au format HH:MM (par exemple 12:00).']);
                }
                $s[$key] = $v;
            }
        }
        if ($in->has('closedWeekdays')) {
            $days = array_values(array_unique($in->ints('closedWeekdays')));
            if ([] !== array_diff($days, range(1, 7)) || 7 === \count($days)) {
                throw new BusinessRuleException(['Jours fermés : de lundi (1) à dimanche (7), au moins un jour ouvert.']);
            }
            sort($days);
            $s['closedWeekdays'] = $days;
        }
        if ($in->has('closedDates')) {
            $dates = [];
            foreach ($in->strings('closedDates') as $d) {
                if (false === \DateTimeImmutable::createFromFormat('!Y-m-d', $d)) {
                    throw new BusinessRuleException(['Date fermée attendue au format AAAA-MM-JJ.']);
                }
                // Les dates passées ne servent plus
                if ($d >= Reservations::now()->format('Y-m-d')) {
                    $dates[$d] = $d;
                }
            }
            ksort($dates);
            $s['closedDates'] = array_values(\array_slice($dates, 0, 100));
        }
        foreach (['ramadanFrom', 'ramadanTo'] as $key) {
            if ($in->has($key)) {
                $v = $in->isNull($key) ? '' : (string) $in->string($key, '', 5);
                if ('' !== $v && 1 !== preg_match('/^([01]\d|2[0-3]):[0-5]\d$/', $v)) {
                    throw new BusinessRuleException(['Heure attendue au format HH:MM (par exemple 20:00).']);
                }
                $s[$key] = '' === $v ? null : $v;
            }
        }
        if ($in->has('autoReminders')) {
            $s['autoReminders'] = (bool) $in->bool('autoReminders');
        }
        if ($in->has('chooseTable')) {
            $s['chooseTable'] = (bool) $in->bool('chooseTable');
        }
        $this->cafe()->setReservationSettings($s);
        $this->em->flush();

        return $this->json($this->cafe()->getReservationSettings());
    }

    /** « Table 4 » ou, pour des tables réunies, « Table 4 + Table 5 » */
    private function tablesLabel(Reservation $r): ?string
    {
        if (null === $r->getDiningTable()) {
            return null;
        }
        $names = [$r->getDiningTable()->getDisplayName()];
        foreach ($r->getExtraTableIds() as $id) {
            $names[] = $this->em->getRepository(DiningTable::class)->find($id)?->getDisplayName() ?? '?';
        }

        return implode(' + ', $names);
    }

    private function table(Payload $in): ?DiningTable
    {
        if (!$in->has('tableId') || null === $in->int('tableId')) {
            return null;
        }
        $table = $this->em->getRepository(DiningTable::class)->find((int) $in->int('tableId'));
        if (null === $table || $table->getCafe() !== $this->cafe() || !$table->isActive()) {
            throw new BusinessRuleException(['Table introuvable.']);
        }

        return $table;
    }

    private function me(): User
    {
        $user = $this->getUser();
        \assert($user instanceof User);

        return $user;
    }

    /** @return array<string, mixed> */
    /** @param array<string, array{visits: int, noShows: int, tag: ?string}> $customers fiche client par numéro */
    private function view(Reservation $r, ?string $baseUrl = null, array $customers = []): array
    {
        // Le lien de suivi du client (qui permet d'annuler à sa place) et le message prêt à envoyer restent au gérant
        $ticket = null === $baseUrl || !$this->isGranted('ROLE_MANAGER') ? null : rtrim($baseUrl, '/').'/menu/'.$r->getCafe()->getMenuToken().'/reservations/'.$r->getTrackingToken();

        return [
            'code' => $r->getArrivalCode(),
            'ticketUrl' => $ticket,
            'message' => null === $ticket ? null : self::message($r, $ticket, $this->tablesLabel($r)),
            'reminderMessage' => null === $ticket ? null : self::reminder($r, $ticket),
            'refusalMessage' => self::refusal($r),
            'remindedAt' => $r->getRemindedAt()?->format(\DateTimeInterface::ATOM),
            'customerConfirmed' => null !== $r->getCustomerConfirmedAt(),
            'customer' => $customers[Reservations::normalizePhone($r->getPhone())] ?? ['visits' => 0, 'noShows' => 0, 'tag' => null],
            'whatsappPhone' => self::internationalPhone($r->getPhone()),
            'id' => $r->getId(),
            'name' => $r->getCustomerName(),
            'phone' => $r->getPhone(),
            'partySize' => $r->getPartySize(),
            'arrivedGuests' => $r->getArrivedGuests(),
            'remainingGuests' => $r->getRemainingGuests(),
            'startsAt' => $r->getStartsAt()->format('Y-m-d\TH:i'),
            'endsAt' => $r->getEndsAt()->format('Y-m-d\TH:i'),
            'durationMinutes' => $r->getDurationMinutes(),
            'note' => $r->getNote(),
            'status' => $r->getStatus(),
            'statusLabel' => $r->getStatusLabel(),
            'source' => $r->getSource(),
            'tableId' => $r->getDiningTable()?->getId(),
            'table' => $this->tablesLabel($r),
            'tableIds' => $r->getTableIds(),
            'tableChosen' => $r->isTableChosen(),
            'reason' => $r->getReason(),
            'handledBy' => $r->getHandledBy()?->getDisplayName(),
        ];
    }

    /** Message de confirmation envoyé au client (WhatsApp ou SMS) : le lien ouvre son QR code d'arrivée */
    private static function message(Reservation $r, string $ticket, ?string $tables): string
    {
        return sprintf(
            "Bonjour %s, votre réservation chez %s est confirmée : %s à %s, %d pers.%s\nÀ votre arrivée, montrez ce QR code à l'accueil : %s\nCode : %s\nIl est valable pour %d personnes : vos invités qui arrivent après vous peuvent montrer ce même message.",
            $r->getCustomerName(), $r->getCafe()->getName(), $r->getStartsAt()->format('d/m/Y'), $r->getStartsAt()->format('H:i'), $r->getPartySize(),
            null === $tables ? '' : ', '.$tables, $ticket, $r->getArrivalCode(), $r->getPartySize(),
        );
    }

    /** Rappel avant l'heure : le client confirme sa venue ou annule depuis sa page */
    private static function reminder(Reservation $r, string $ticket): string
    {
        $today = Reservations::now()->format('Y-m-d') === $r->getStartsAt()->format('Y-m-d');

        return sprintf(
            "Bonjour %s, petit rappel : votre table chez %s vous attend %s à %s (%d pers.).\nMerci de confirmer votre venue, ou d'annuler si vous ne pouvez pas venir : %s",
            $r->getCustomerName(), $r->getCafe()->getName(), $today ? 'aujourd\'hui' : 'le '.$r->getStartsAt()->format('d/m/Y'), $r->getStartsAt()->format('H:i'), $r->getPartySize(), $ticket,
        );
    }

    /** Réponse au client quand sa demande est refusée ou sa réservation annulée par l'établissement */
    private static function refusal(Reservation $r): ?string
    {
        if (!\in_array($r->getStatus(), [Reservation::REFUSED, Reservation::CANCELLED], true)) {
            return null;
        }

        return sprintf(
            "Bonjour %s, nous sommes désolés : %s ne peut pas vous recevoir le %s à %s%s.\nN'hésitez pas à nous appeler pour trouver un autre moment.",
            $r->getCustomerName(), $r->getCafe()->getName(), $r->getStartsAt()->format('d/m/Y'), $r->getStartsAt()->format('H:i'),
            null === $r->getReason() ? '' : ' ('.$r->getReason().')',
        );
    }

    /** Numéro au format international sans « + » (wa.me) : 8 chiffres tunisiens → 216… */
    private static function internationalPhone(string $phone): string
    {
        $digits = (string) preg_replace('/\D/', '', $phone);
        if (str_starts_with($digits, '00')) {
            $digits = substr($digits, 2);
        }

        return 8 === \strlen($digits) ? '216'.$digits : $digits;
    }
}
