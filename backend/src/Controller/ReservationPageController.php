<?php

namespace App\Controller;

use App\Api\Payload;
use App\Entity\Cafe;
use App\Entity\Reservation;
use App\Enum\Feature;
use App\Exception\BusinessRuleException;
use App\Exception\ReservationsNotOffered;
use App\Repository\CafeRepository;
use App\Service\Reservations\Reservations;
use Doctrine\ORM\EntityManagerInterface;
use Symfony\Bundle\FrameworkBundle\Controller\AbstractController;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\HttpFoundation\Response;
use Symfony\Component\RateLimiter\RateLimiterFactory;
use Symfony\Component\Routing\Attribute\Route;

/**
 * Réservation en ligne, depuis la carte publique : le client envoie sa demande sans compte,
 * puis suit sa réservation (et peut l'annuler) avec le lien qu'on lui donne.
 */
final class ReservationPageController extends AbstractController
{
    #[Route('/menu/{token}/reserver', name: 'reservation_form', requirements: ['token' => '[0-9a-f]{32}'], methods: ['GET'])]
    public function form(string $token, CafeRepository $cafes, \App\Service\Room\RoomPlan $room): Response
    {
        $cafe = $this->open($token, $cafes);
        $settings = $cafe->getReservationSettings();
        $now = Reservations::now();

        return $this->render('reservations/form.html.twig', [
            'cafe' => $cafe, 'token' => $token, 'settings' => $settings, 'choosesTable' => $room->offersChoice($cafe),
            'times' => self::times($settings['openFrom'], $settings['openTo']),
            'minDate' => $now->format('Y-m-d'), 'maxDate' => $now->modify(sprintf('+%d days', $settings['daysAhead']))->format('Y-m-d'),
        ]);
    }

    /** Heures pleines pour un jour et un groupe : ?date=AAAA-MM-JJ&size=N → { full: ["20:00", …] } */
    #[Route('/menu/{token}/reservations/full', requirements: ['token' => '[0-9a-f]{32}'], methods: ['GET'])]
    public function full(string $token, Request $request, CafeRepository $cafes, Reservations $reservations): JsonResponse
    {
        $cafe = $this->open($token, $cafes);
        $day = \DateTimeImmutable::createFromFormat('!Y-m-d', (string) $request->query->get('date', ''));
        if (false === $day) {
            return new JsonResponse(['full' => []]);
        }
        // Jour fermé : aucune heure ; Ramadan : ses heures à lui
        $hours = Reservations::hoursFor($cafe, $day);
        if (null === $hours) {
            return new JsonResponse(['closed' => true, 'times' => [], 'full' => []]);
        }
        $times = self::times($hours[0], $hours[1]);

        return new JsonResponse(['closed' => false, 'times' => $times, 'full' => $reservations->fullTimes($cafe, $day, $times, $request->query->getInt('size', 2))]);
    }

    /** Tables à choisir sur le plan : ?date=AAAA-MM-JJ&time=HH:MM&size=N → { offered, tables, options, landmarks } ; jamais le nom d'un client */
    #[Route('/menu/{token}/reservations/tables', requirements: ['token' => '[0-9a-f]{32}'], methods: ['GET'])]
    public function tables(string $token, Request $request, CafeRepository $cafes, Reservations $reservations): JsonResponse
    {
        $cafe = $this->open($token, $cafes);
        $at = Reservations::parse($request->query->get('date', '').'T'.$request->query->get('time', ''));
        $choice = null === $at ? null : $reservations->tableChoice($cafe, $at, $request->query->getInt('size', 2));
        $response = new JsonResponse(null === $choice ? ['offered' => false] : ['offered' => true] + $choice);
        $response->headers->set('Cache-Control', 'no-store');

        return $response;
    }

    /** { name, phone, partySize, startsAt: "AAAA-MM-JJTHH:MM", note?, tableIds? } */
    #[Route('/menu/{token}/reservations', requirements: ['token' => '[0-9a-f]{32}'], methods: ['POST'])]
    public function request(string $token, Request $request, CafeRepository $cafes, Reservations $reservations, RateLimiterFactory $reservationRequestLimiter): JsonResponse
    {
        $cafe = $this->open($token, $cafes);
        // JSON seulement : un formulaire d'un autre site ne peut pas envoyer de demande à la place du client
        if ('json' !== $request->getContentTypeFormat()) {
            return new JsonResponse(['errors' => ['Requête attendue au format JSON.']], Response::HTTP_UNSUPPORTED_MEDIA_TYPE);
        }
        if (!$reservationRequestLimiter->create($request->getClientIp() ?? 'inconnu')->consume()->isAccepted()) {
            return new JsonResponse(['errors' => ['Trop de demandes envoyées : réessayez plus tard ou appelez l\'établissement.']], Response::HTTP_TOO_MANY_REQUESTS);
        }
        try {
            $in = Payload::fromRequest($request);
            // Champ piège rempli : un robot, rien n'est enregistré ni envoyé à l'équipe
            if ('' !== (string) $in->string('website', '', 200)) {
                return new JsonResponse(['errors' => ['Demande refusée. Appelez l\'établissement.']], Response::HTTP_UNPROCESSABLE_ENTITY);
            }
            $r = $reservations->request($cafe, (string) $in->string('name', '', 120), (string) $in->string('phone', '', 30), (int) $in->int('partySize', 0),
                Reservations::parse((string) $in->string('startsAt', '', 30)), $in->string('note', null, 400), \array_slice($in->ints('tableIds'), 0, 3));
        } catch (BusinessRuleException $e) {
            return new JsonResponse(['errors' => $e->getErrors()], Response::HTTP_UNPROCESSABLE_ENTITY);
        }

        return new JsonResponse(['tracking' => $r->getTrackingToken(), 'url' => sprintf('/menu/%s/reservations/%s', $token, $r->getTrackingToken())], Response::HTTP_CREATED);
    }

    /** Suivi de la réservation par le client */
    #[Route('/menu/{token}/reservations/{tracking}', requirements: ['token' => '[0-9a-f]{32}', 'tracking' => '[0-9a-f]{32}'], methods: ['GET'])]
    public function track(string $token, string $tracking, CafeRepository $cafes, EntityManagerInterface $em, Reservations $reservations, \App\Service\Push\WebPush $push, #[\Symfony\Component\DependencyInjection\Attribute\Autowire(env: 'PUBLIC_BASE_URL')] string $baseUrl): Response
    {
        $cafe = $this->venue($token, $cafes);
        $r = $this->find($cafe, $tracking, $em);
        $reservations->expireStale($cafe);
        // QR code d'arrivée : il contient le lien de cette page, scanné par l'accueil dans Mhasbi
        $qr = null;
        if (\in_array($r->getStatus(), [Reservation::PENDING, Reservation::CONFIRMED], true) || (Reservation::ARRIVED === $r->getStatus() && $r->getRemainingGuests() > 0)) {
            $png = (new \Endroid\QrCode\Builder\Builder(writer: new \Endroid\QrCode\Writer\PngWriter(), data: rtrim($baseUrl, '/').'/menu/'.$token.'/reservations/'.$tracking, size: 320, margin: 12))->build()->getString();
            $qr = 'data:image/png;base64,'.base64_encode($png);
        }
        $response = $this->render('reservations/track.html.twig', [
            'cafe' => $cafe, 'r' => $r, 'token' => $token, 'qr' => $qr,
            'tables' => implode(' + ', array_filter(array_map(static fn (int $id) => $em->find(\App\Entity\DiningTable::class, $id)?->getDisplayName(), $r->getTableIds()))),
            'pushKey' => \in_array($r->getStatus(), [Reservation::PENDING, Reservation::CONFIRMED], true) && $push->enabled() ? $push->publicKey() : null,
            'canChange' => \in_array($r->getStatus(), [Reservation::PENDING, Reservation::CONFIRMED], true) && $r->getStartsAt() > Reservations::now()->modify('+2 hours'),
            // Après minuit, le formulaire demande la date de la soirée, comme à la réservation
            'serviceDay' => $day = Reservations::serviceDay($cafe, $r->getStartsAt()),
            'pastMidnight' => null !== ($hours = Reservations::hoursFor($cafe, $day)) && $hours[0] > $hours[1],
            'maxPartySize' => $cafe->getReservationSettings()['maxPartySize'],
            'canConfirm' => Reservation::CONFIRMED === $r->getStatus() && null === $r->getCustomerConfirmedAt() && $r->getStartsAt() > Reservations::now()->modify('-30 minutes'),
            'canCancel' => \in_array($r->getStatus(), [Reservation::PENDING, Reservation::CONFIRMED], true) && $r->getStartsAt() > Reservations::now(),
        ]);
        $response->headers->set('Cache-Control', 'no-store');

        return $response;
    }

    /** Le client confirme sa venue (lien du rappel) */
    #[Route('/menu/{token}/reservations/{tracking}/confirm', requirements: ['token' => '[0-9a-f]{32}', 'tracking' => '[0-9a-f]{32}'], methods: ['POST'])]
    public function confirm(string $token, string $tracking, Request $request, CafeRepository $cafes, EntityManagerInterface $em, Reservations $reservations): JsonResponse
    {
        $cafe = $this->venue($token, $cafes);
        if ('json' !== $request->getContentTypeFormat()) {
            return new JsonResponse(['errors' => ['Requête attendue au format JSON.']], Response::HTTP_UNSUPPORTED_MEDIA_TYPE);
        }
        try {
            $reservations->confirmByCustomer($this->find($cafe, $tracking, $em));
        } catch (BusinessRuleException $e) {
            return new JsonResponse(['errors' => $e->getErrors()], Response::HTTP_UNPROCESSABLE_ENTITY);
        }

        return new JsonResponse(['customerConfirmed' => true]);
    }

    /** Le client change l'heure ou le nombre de personnes : { startsAt: "AAAA-MM-JJTHH:MM", partySize } */
    #[Route('/menu/{token}/reservations/{tracking}/change', requirements: ['token' => '[0-9a-f]{32}', 'tracking' => '[0-9a-f]{32}'], methods: ['POST'])]
    public function change(string $token, string $tracking, Request $request, CafeRepository $cafes, EntityManagerInterface $em, Reservations $reservations): JsonResponse
    {
        $cafe = $this->venue($token, $cafes);
        if ('json' !== $request->getContentTypeFormat()) {
            return new JsonResponse(['errors' => ['Requête attendue au format JSON.']], Response::HTTP_UNSUPPORTED_MEDIA_TYPE);
        }
        $r = $this->find($cafe, $tracking, $em);
        try {
            $in = Payload::fromRequest($request);
            $reservations->changeByCustomer($r, Reservations::parse((string) $in->string('startsAt', '', 30)), (int) $in->int('partySize', 0));
        } catch (BusinessRuleException $e) {
            return new JsonResponse(['errors' => $e->getErrors()], Response::HTTP_UNPROCESSABLE_ENTITY);
        }

        return new JsonResponse(['status' => $r->getStatus(), 'startsAt' => $r->getStartsAt()->format('Y-m-d\TH:i'), 'partySize' => $r->getPartySize()]);
    }

    /** Le client accepte les notifications : il sera prévenu quand sa réservation est confirmée. { endpoint, keys: { p256dh, auth } } */
    #[Route('/menu/{token}/reservations/{tracking}/push', requirements: ['token' => '[0-9a-f]{32}', 'tracking' => '[0-9a-f]{32}'], methods: ['POST'])]
    public function push(string $token, string $tracking, Request $request, CafeRepository $cafes, EntityManagerInterface $em, \App\Service\Push\WebPush $push): JsonResponse
    {
        $cafe = $this->venue($token, $cafes);
        if ('json' !== $request->getContentTypeFormat()) {
            return new JsonResponse(['errors' => ['Requête attendue au format JSON.']], Response::HTTP_UNSUPPORTED_MEDIA_TYPE);
        }
        $r = $this->find($cafe, $tracking, $em);
        try {
            if (!$push->enabled() || !\in_array($r->getStatus(), [Reservation::PENDING, Reservation::CONFIRMED], true)) {
                throw new BusinessRuleException(['Les notifications ne sont pas disponibles pour cette réservation.']);
            }
            $in = $request->toArray();
            $push->subscribe(null, $r, \is_string($in['endpoint'] ?? null) ? $in['endpoint'] : '',
                \is_string($in['keys']['p256dh'] ?? null) ? $in['keys']['p256dh'] : '', \is_string($in['keys']['auth'] ?? null) ? $in['keys']['auth'] : '');
        } catch (BusinessRuleException $e) {
            return new JsonResponse(['errors' => $e->getErrors()], Response::HTTP_UNPROCESSABLE_ENTITY);
        }

        return new JsonResponse(['subscribed' => true], Response::HTTP_CREATED);
    }

    /** Service worker des notifications pour les pages publiques (/menu/…) */
    #[Route('/menu/push-sw.js', methods: ['GET'], priority: 10)]
    public function serviceWorker(#[\Symfony\Component\DependencyInjection\Attribute\Autowire('%kernel.project_dir%')] string $dir): Response
    {
        $file = $dir.'/public/app/push-sw.js';
        if (!is_file($file)) {
            throw $this->createNotFoundException();
        }

        return new Response((string) file_get_contents($file), 200, ['Content-Type' => 'text/javascript; charset=utf-8', 'Cache-Control' => 'no-cache']);
    }

    #[Route('/menu/{token}/reservations/{tracking}/cancel', requirements: ['token' => '[0-9a-f]{32}', 'tracking' => '[0-9a-f]{32}'], methods: ['POST'])]
    public function cancel(string $token, string $tracking, Request $request, CafeRepository $cafes, EntityManagerInterface $em, Reservations $reservations): JsonResponse
    {
        $cafe = $this->venue($token, $cafes);
        if ('json' !== $request->getContentTypeFormat()) {
            return new JsonResponse(['errors' => ['Requête attendue au format JSON.']], Response::HTTP_UNSUPPORTED_MEDIA_TYPE);
        }
        try {
            $reservations->cancelByCustomer($this->find($cafe, $tracking, $em));
        } catch (BusinessRuleException $e) {
            return new JsonResponse(['errors' => $e->getErrors()], Response::HTTP_UNPROCESSABLE_ENTITY);
        }

        return new JsonResponse(['status' => 'cancelled']);
    }

    /** @return list<string> heures proposées, de quart d'heure en quart d'heure, jusqu'à la dernière arrivée */
    private static function times(string $from, string $to): array
    {
        [$h, $m] = array_map('intval', explode(':', $from));
        $start = $h * 60 + $m;
        $end = $start + Reservations::lastArrivalOffset($from, $to);
        $times = [];
        for ($t = (int) (ceil($start / 15) * 15); $t <= $end; $t += 15) {
            $times[] = sprintf('%02d:%02d', intdiv($t % 1440, 60), $t % 60);
        }

        return $times;
    }

    /** L'établissement, si son activité prend des réservations : sinon une page simple, pour ce lien comme pour un ancien suivi. */
    private function venue(string $token, CafeRepository $cafes): Cafe
    {
        $cafe = $cafes->findOneBy(['menuToken' => $token]) ?? throw $this->createNotFoundException();
        if (!Feature::Reservations->existsFor($cafe->getBusinessType())) {
            throw new ReservationsNotOffered($cafe);
        }

        return $cafe;
    }

    private function open(string $token, CafeRepository $cafes): Cafe
    {
        $cafe = $this->venue($token, $cafes);
        if (!$cafe->hasFeature(Feature::Reservations) || !$cafe->hasFeature(Feature::PublicMenu) || !$cafe->getReservationSettings()['online']) {
            throw $this->createNotFoundException();
        }

        return $cafe;
    }

    private function find(Cafe $cafe, string $tracking, EntityManagerInterface $em): Reservation
    {
        $r = $em->getRepository(Reservation::class)->findOneBy(['trackingToken' => $tracking]);
        if (null === $r || $r->getCafe() !== $cafe) {
            throw $this->createNotFoundException();
        }

        return $r;
    }
}
