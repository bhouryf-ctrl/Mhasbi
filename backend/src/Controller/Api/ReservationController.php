<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\DiningTable;
use App\Entity\Reservation;
use App\Entity\User;
use App\Exception\BusinessRuleException;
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
    public function list(Request $request, Reservations $reservations, #[Autowire(env: 'PUBLIC_BASE_URL')] string $baseUrl): JsonResponse
    {
        $date = \DateTimeImmutable::createFromFormat('!Y-m-d', (string) $request->query->get('date', '')) ?: Reservations::now()->setTime(0, 0);
        $cafe = $this->cafe();
        $day = $reservations->forDay($cafe, $date);
        $tables = $this->em->getRepository(DiningTable::class)->findBy(['cafe' => $cafe, 'active' => true], ['number' => 'ASC']);
        $held = $reservations->heldTables($cafe);
        $settings = $cafe->getReservationSettings();

        return $this->json([
            'date' => $date->format('Y-m-d'),
            'reservations' => array_map($this->view(...), $day),
            'pending' => array_map($this->view(...), $reservations->pending($cafe)),
            'totals' => [
                'count' => \count(array_filter($day, static fn (Reservation $r) => $r->holdsTable())),
                'people' => array_sum(array_map(static fn (Reservation $r) => $r->holdsTable() ? $r->getPartySize() : 0, $day)),
            ],
            'tables' => array_map(static fn (DiningTable $t) => [
                'id' => $t->getId(), 'name' => $t->getDisplayName(),
                'heldBy' => isset($held[$t->getId()]) ? $held[$t->getId()]->getCustomerName() : null,
                'heldAt' => isset($held[$t->getId()]) ? $held[$t->getId()]->getStartsAt()->format('H:i') : null,
            ], $tables),
            'settings' => $settings,
            'onlineUrl' => $cafe->hasFeature(\App\Enum\Feature::PublicMenu) && $settings['online'] ? rtrim($baseUrl, '/').'/menu/'.$cafe->getMenuToken().'/reserver' : null,
            'canManage' => $this->isGranted('ROLE_MANAGER'),
        ]);
    }

    /** Saisie par l'équipe : { name, phone, partySize, startsAt: "AAAA-MM-JJTHH:MM", note?, tableId?, durationMinutes? } */
    #[Route('', methods: ['POST'])]
    public function create(Request $request, Reservations $reservations): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $r = $reservations->create($this->cafe(), $this->me(), (string) $in->string('name', '', 120), (string) $in->string('phone', '', 30), (int) $in->int('partySize', 0),
            Reservations::parse((string) $in->string('startsAt', '', 30)), $in->string('note', null, 400), $this->table($in), $in->has('durationMinutes') ? $in->int('durationMinutes') : null);

        return $this->json($this->view($r), 201);
    }

    #[Route('/{id}', methods: ['PUT'], requirements: ['id' => '\d+'])]
    public function update(int $id, Request $request, Reservations $reservations): JsonResponse
    {
        $r = $this->own(Reservation::class, $id);
        $in = Payload::fromRequest($request);
        $reservations->update($r, (string) $in->string('name', '', 120), (string) $in->string('phone', '', 30), (int) $in->int('partySize', 0),
            Reservations::parse((string) $in->string('startsAt', '', 30)), $in->string('note', null, 400), $this->table($in), $in->has('durationMinutes') ? $in->int('durationMinutes') : null);

        return $this->json($this->view($r));
    }

    /** Confirmation d'une demande en ligne : { tableId? } */
    #[Route('/{id}/confirm', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function confirm(int $id, Request $request, Reservations $reservations): JsonResponse
    {
        $r = $this->own(Reservation::class, $id);
        $reservations->confirm($r, $this->me(), $this->table(Payload::fromRequest($request)));

        return $this->json($this->view($r));
    }

    /** Table attribuée ou retirée : { tableId: id | null } */
    #[Route('/{id}/table', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function setTable(int $id, Request $request, Reservations $reservations): JsonResponse
    {
        $r = $this->own(Reservation::class, $id);
        $reservations->setTable($r, $this->table(Payload::fromRequest($request)));

        return $this->json($this->view($r));
    }

    /** refuse | cancel | arrived | no-show : { reason? } */
    #[Route('/{id}/{action}', methods: ['POST'], requirements: ['id' => '\d+', 'action' => 'refuse|cancel|arrived|no-show'])]
    public function close(int $id, string $action, Request $request, Reservations $reservations): JsonResponse
    {
        if ('arrived' !== $action) {
            $this->denyAccessUnlessGranted('ROLE_MANAGER');
        }
        $r = $this->own(Reservation::class, $id);
        $status = ['refuse' => Reservation::REFUSED, 'cancel' => Reservation::CANCELLED, 'arrived' => Reservation::ARRIVED, 'no-show' => Reservation::NO_SHOW][$action];
        $reservations->close($r, $this->me(), $status, Payload::fromRequest($request)->string('reason', null, 200));

        return $this->json($this->view($r));
    }

    /** Réglages : { online?, maxPartySize?, durationMinutes?, openFrom?, openTo?, daysAhead?, noticeMinutes? } */
    #[Route('/settings', methods: ['PUT'])]
    public function settings(Request $request): JsonResponse
    {
        $in = Payload::fromRequest($request);
        $s = [];
        if ($in->has('online')) {
            $s['online'] = (bool) $in->bool('online');
        }
        foreach (['maxPartySize' => [1, 60], 'durationMinutes' => [15, 600], 'daysAhead' => [1, 365], 'noticeMinutes' => [0, 2880]] as $key => [$min, $max]) {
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
        $this->cafe()->setReservationSettings($s);
        $this->em->flush();

        return $this->json($this->cafe()->getReservationSettings());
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
    private function view(Reservation $r): array
    {
        return [
            'id' => $r->getId(),
            'name' => $r->getCustomerName(),
            'phone' => $r->getPhone(),
            'partySize' => $r->getPartySize(),
            'startsAt' => $r->getStartsAt()->format('Y-m-d\TH:i'),
            'endsAt' => $r->getEndsAt()->format('Y-m-d\TH:i'),
            'durationMinutes' => $r->getDurationMinutes(),
            'note' => $r->getNote(),
            'status' => $r->getStatus(),
            'statusLabel' => $r->getStatusLabel(),
            'source' => $r->getSource(),
            'tableId' => $r->getDiningTable()?->getId(),
            'table' => $r->getDiningTable()?->getDisplayName(),
            'reason' => $r->getReason(),
            'handledBy' => $r->getHandledBy()?->getDisplayName(),
        ];
    }
}
