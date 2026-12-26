<?php

namespace App\Service\Reservations;

use App\Entity\Cafe;
use App\Entity\DiningTable;
use App\Entity\Reservation;
use App\Entity\User;
use App\Enum\AccountRole;
use App\Enum\Feature;
use App\Exception\BusinessRuleException;
use App\Exception\TableTaken;
use App\Service\Mail\Mails;
use App\Service\Room\RoomPlan;
use Doctrine\DBAL\LockMode;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Réservations de tables. Les heures sont l'heure de Tunisie, enregistrées telles quelles (sans fuseau) :
 * « 20:00 » reste « 20:00 » pour le client, l'équipe et le serveur.
 */
final class Reservations
{
    /** Minutes avant l'heure de la réservation où la table apparaît comme réservée sur le plan */
    public const HOLD_BEFORE = 30;
    /** Demandes en attente au plus, par numéro de téléphone */
    public const MAX_PENDING_PER_PHONE = 3;
    public const STAFF_MAX_PARTY = 60;
    /** Dernière arrivée possible en ligne : tant de minutes avant la fermeture */
    public const LAST_ARRIVAL_BEFORE_CLOSING = 30;

    public function __construct(
        private readonly EntityManagerInterface $em,
        private readonly Mails $mails,
        private readonly \App\Service\Push\WebPush $push,
        private readonly RoomPlan $room,
        #[\Symfony\Component\DependencyInjection\Attribute\Autowire(env: 'PUBLIC_BASE_URL')] private readonly string $baseUrl = '',
    ) {
    }

    /** Heure de Tunisie, sans fuseau (comme les heures enregistrées) */
    public static function now(): \DateTimeImmutable
    {
        return new \DateTimeImmutable((new \DateTimeImmutable('now', new \DateTimeZone('Africa/Tunis')))->format('Y-m-d H:i:s'));
    }

    /** « 2026-12-24T20:00 » → date et heure ; null si illisible */
    public static function parse(string $value): ?\DateTimeImmutable
    {
        $d = \DateTimeImmutable::createFromFormat('!Y-m-d\TH:i', mb_substr(trim($value), 0, 16));

        return false === $d ? null : $d;
    }

    /**
     * Demande du client sur la carte en ligne : à confirmer par l'équipe.
     * Une table choisie sur le plan est gardée dès la demande, le temps que l'équipe réponde.
     *
     * @param list<int> $tableIds table choisie, ou deux tables à réunir ; vide : l'équipe choisira
     */
    public function request(Cafe $cafe, string $name, string $phone, int $partySize, ?\DateTimeImmutable $startsAt, ?string $note, array $tableIds = []): Reservation
    {
        $settings = $cafe->getReservationSettings();
        if (!$cafe->hasFeature(Feature::Reservations) || !$settings['online']) {
            throw new BusinessRuleException(['La réservation en ligne n\'est pas ouverte : appelez l\'établissement.']);
        }
        [$name, $phone] = $this->checkPerson($name, $phone);
        if ($partySize < 1 || $partySize > $settings['maxPartySize']) {
            throw new BusinessRuleException([sprintf('Nombre de personnes : de 1 à %d. Pour un groupe plus grand, appelez l\'établissement.', $settings['maxPartySize'])]);
        }
        if (null === $startsAt) {
            throw new BusinessRuleException(['Choisissez la date et l\'heure.']);
        }
        // Jour fermé (jour de repos, Aïd, congés) ou horaires du Ramadan
        $hours = self::hoursFor($cafe, $startsAt);
        if (null === $hours) {
            throw new BusinessRuleException(['L\'établissement est fermé ce jour-là : choisissez un autre jour.']);
        }
        [$settings['openFrom'], $settings['openTo']] = $hours;
        // Le jour choisi est celui du service : après minuit, c'est le lendemain matin
        $startsAt = self::serviceTime($settings['openFrom'], $settings['openTo'], $startsAt);
        $now = self::now();
        if ($startsAt < $now->modify(sprintf('+%d minutes', $settings['noticeMinutes']))) {
            throw new BusinessRuleException([sprintf('Réservez au moins %s à l\'avance, ou appelez l\'établissement.', self::duration($settings['noticeMinutes']))]);
        }
        if ($startsAt > $now->setTime(23, 59)->modify(sprintf('+%d days', $settings['daysAhead']))) {
            throw new BusinessRuleException([sprintf('Réservation possible jusqu\'à %d jours à l\'avance.', $settings['daysAhead'])]);
        }
        if (!self::isOpenAt($settings['openFrom'], $settings['openTo'], $startsAt)) {
            throw new BusinessRuleException([sprintf('Réservations de %s à %s (dernière arrivée %s avant la fermeture).', $settings['openFrom'], $settings['openTo'], self::duration(self::LAST_ARRIVAL_BEFORE_CLOSING))]);
        }
        if (null !== $note && mb_strlen($note) > 200) {
            throw new BusinessRuleException(['Remarque trop longue : 200 caractères au plus.']);
        }
        if (!$this->hasRoom($cafe, $startsAt, $partySize)) {
            throw new BusinessRuleException(['Complet à cette heure-là : choisissez une autre heure ou appelez l\'établissement.']);
        }
        $pending = (int) $this->em->createQuery('SELECT COUNT(r.id) FROM App\Entity\Reservation r WHERE r.cafe = :cafe AND r.phone IN (:phones) AND r.status = :status AND r.startsAt >= :now')
            ->setParameters(['cafe' => $cafe, 'phones' => self::phoneVariants($phone), 'status' => Reservation::PENDING, 'now' => $now])->getSingleScalarResult();
        if ($pending >= self::MAX_PENDING_PER_PHONE) {
            throw new BusinessRuleException(['Plusieurs demandes à ce numéro attendent déjà une réponse : patientez ou appelez l\'établissement.']);
        }
        // Plafond par café : une vague de fausses demandes ne noie pas l'équipe
        $today = (int) $this->em->createQuery('SELECT COUNT(r.id) FROM App\Entity\Reservation r WHERE r.cafe = :cafe AND r.status = :status AND r.createdAt >= :since')
            ->setParameters(['cafe' => $cafe, 'status' => Reservation::PENDING, 'since' => $now->modify('-1 day')])->getSingleScalarResult();
        if ($today >= self::MAX_PENDING_PER_CAFE) {
            throw new BusinessRuleException(['Trop de demandes en attente aujourd\'hui : appelez l\'établissement.']);
        }
        $reservation = new Reservation($cafe, $name, $phone, $partySize, $startsAt, $settings['durationMinutes'], $note, 'online');
        if ([] === $tableIds) {
            $this->em->persist($reservation);
            $this->em->flush();
        } else {
            $around = $this->around($cafe, $startsAt);
            foreach ($around as $other) {
                // Un même numéro ne garde pas plusieurs tables à la même heure
                if ($other->holdsTable() && null !== $other->getDiningTable() && \in_array($other->getPhone(), self::phoneVariants($phone), true) && $other->overlaps($startsAt, $reservation->getEndsAt())) {
                    throw new BusinessRuleException(['Vous avez déjà une réservation à cette heure-là : changez-la depuis votre page de suivi, ou appelez l\'établissement.']);
                }
            }
            $tables = $this->room->pick($cafe, $tableIds, $partySize, $around, $startsAt, $reservation->getEndsAt());
            try {
                $this->em->wrapInTransaction(function () use ($reservation, $tables): void {
                    $this->em->persist($reservation);
                    $this->assignMany($reservation, $tables);
                    $reservation->markTableChosen();
                    $this->em->flush();
                });
            } catch (TableTaken) {
                // Prise à l'instant par quelqu'un d'autre : le client ne voit pas par qui
                throw new BusinessRuleException(['Cette table vient d\'être prise : choisissez-en une autre.']);
            }
        }
        $this->notifyTeam($reservation);

        return $reservation;
    }

    /** Saisie par l'équipe (téléphone, sur place) : confirmée aussitôt, avec ou sans table. */
    public function create(Cafe $cafe, User $by, string $name, string $phone, int $partySize, ?\DateTimeImmutable $startsAt, ?string $note, ?DiningTable $table, ?int $duration = null): Reservation
    {
        [$name, $phone, $partySize, $startsAt, $duration] = $this->checkStaff($cafe, $name, $phone, $partySize, $startsAt, $note, $duration);
        $reservation = new Reservation($cafe, $name, $phone, $partySize, $startsAt, $duration, $note, 'staff');
        $this->em->wrapInTransaction(function () use ($reservation, $by, $table): void {
            $this->em->persist($reservation);
            $reservation->setStatus(Reservation::CONFIRMED, $by);
            $this->assign($reservation, $table);
            $this->em->flush();
        });

        return $reservation;
    }

    /**
     * Modification par l'équipe (nom, téléphone, groupe, heure, durée, remarque, table).
     * Même table principale : les tables réunies restent gardées, et sont revérifiées si l'heure ou le groupe change.
     */
    public function update(Reservation $reservation, string $name, string $phone, int $partySize, ?\DateTimeImmutable $startsAt, ?string $note, ?DiningTable $table, ?int $duration = null): void
    {
        if (!$reservation->holdsTable()) {
            throw new BusinessRuleException(['Cette réservation est terminée : elle ne se modifie plus.']);
        }
        [$name, $phone, $partySize, $startsAt, $duration] = $this->checkStaff($reservation->getCafe(), $name, $phone, $partySize, $startsAt, $note, $duration, $reservation);
        $this->em->wrapInTransaction(function () use ($reservation, $name, $phone, $partySize, $startsAt, $duration, $note, $table): void {
            $reservation->update($name, $phone, $partySize, $startsAt, $duration, $note);
            $this->assignKeepingJoined($reservation, $table);
            $this->em->flush();
        });
    }

    public function confirm(Reservation $reservation, User $by, ?DiningTable $table): void
    {
        if (Reservation::PENDING !== $reservation->getStatus()) {
            throw new BusinessRuleException([sprintf('Cette réservation n\'est plus à confirmer (%s).', mb_strtolower($reservation->getStatusLabel()))]);
        }
        $this->em->wrapInTransaction(function () use ($reservation, $by, $table): void {
            $reservation->setStatus(Reservation::CONFIRMED, $by);
            $this->assignKeepingJoined($reservation, $table);
            $this->em->flush();
        });
        // Le client qui suit sa demande depuis sa page est prévenu sur son téléphone
        $r = $reservation;
        $this->push->notifyReservation($r, sprintf('Réservation confirmée chez %s', $r->getCafe()->getName()),
            sprintf('%s à %s, %d pers.%s Touchez pour voir votre QR code d\'arrivée.', $r->getStartsAt()->format('d/m/Y'), $r->getStartsAt()->format('H:i'), $r->getPartySize(),
                null === $r->getDiningTable() ? '' : ' '.$r->getDiningTable()->getDisplayName().'.'),
            rtrim($this->baseUrl, '/').'/menu/'.$r->getCafe()->getMenuToken().'/reservations/'.$r->getTrackingToken());
    }

    /** Table attribuée ou changée (null : sans table) */
    public function setTable(Reservation $reservation, ?DiningTable $table): void
    {
        if (!$reservation->holdsTable()) {
            throw new BusinessRuleException(['Cette réservation est terminée.']);
        }
        $this->em->wrapInTransaction(function () use ($reservation, $table): void {
            $this->assign($reservation, $table);
            $this->em->flush();
        });
    }

    /** refused, cancelled, arrived, no_show ou left (client reparti, table libérée) */
    public function close(Reservation $reservation, ?User $by, string $status, ?string $reason = null): void
    {
        $allowed = match ($status) {
            Reservation::REFUSED => [Reservation::PENDING],
            Reservation::CANCELLED => [Reservation::PENDING, Reservation::CONFIRMED],
            Reservation::ARRIVED, Reservation::NO_SHOW => [Reservation::CONFIRMED, Reservation::PENDING],
            Reservation::LEFT => [Reservation::ARRIVED],
            default => throw new BusinessRuleException(['Action inconnue.']),
        };
        if (!\in_array($reservation->getStatus(), $allowed, true)) {
            throw new BusinessRuleException([sprintf('Impossible : cette réservation est « %s ».', mb_strtolower($reservation->getStatusLabel()))]);
        }
        // « Arrivé » ou « pas venu » se notent le jour même (ou la nuit du service), pas une semaine avant
        if (\in_array($status, [Reservation::ARRIVED, Reservation::NO_SHOW], true) && abs($reservation->getStartsAt()->getTimestamp() - self::now()->getTimestamp()) > 12 * 3600) {
            throw new BusinessRuleException([sprintf('Cette réservation est pour le %s à %s : notez-la le jour même.', $reservation->getStartsAt()->format('d/m'), $reservation->getStartsAt()->format('H:i'))]);
        }
        $reservation->setStatus($status, $by, $reason ?? '');
        if (Reservation::ARRIVED === $status) {
            // Noté arrivé depuis le carnet (sans scan) : tout le groupe est entré
            $reservation->admitGuests($reservation->getRemainingGuests());
        }
        $this->em->flush();
        // Le client qui suit sa demande est prévenu d'un refus ou d'une annulation
        if (\in_array($status, [Reservation::REFUSED, Reservation::CANCELLED], true)) {
            $r = $reservation;
            $this->push->notifyReservation($r, sprintf('%s chez %s', Reservation::REFUSED === $status ? 'Réservation refusée' : 'Réservation annulée', $r->getCafe()->getName()),
                sprintf('%s à %s.%s', $r->getStartsAt()->format('d/m/Y'), $r->getStartsAt()->format('H:i'), '' === (string) $reason ? '' : ' '.$reason),
                rtrim($this->baseUrl, '/').'/menu/'.$r->getCafe()->getMenuToken().'/reservations/'.$r->getTrackingToken());
        }
    }

    /**
     * Entrée avec le QR code : un scan par personne. Le groupe peut arriver en plusieurs fois
     * (le client transfère son QR code), jamais au-delà du nombre de places réservées.
     */
    public function admit(Reservation $reservation, ?User $by, int $count = 1): void
    {
        if (!\in_array($reservation->getStatus(), [Reservation::PENDING, Reservation::CONFIRMED, Reservation::ARRIVED], true)) {
            throw new BusinessRuleException([sprintf('Impossible : cette réservation est « %s ».', mb_strtolower($reservation->getStatusLabel()))]);
        }
        $remaining = $reservation->getRemainingGuests();
        if (0 === $remaining) {
            throw new BusinessRuleException([sprintf('Complet : les %d personnes de cette réservation sont déjà entrées. Personne d\'autre ne peut entrer avec ce QR code.', $reservation->getPartySize())]);
        }
        if ($count < 1 || $count > $remaining) {
            throw new BusinessRuleException([sprintf('Il ne reste que %d place(s) sur cette réservation (%d/%d déjà entrées).', $remaining, $reservation->getArrivedGuests(), $reservation->getPartySize())]);
        }
        if (Reservation::ARRIVED !== $reservation->getStatus()) {
            $reservation->setStatus(Reservation::ARRIVED, $by);
        }
        $reservation->admitGuests($count);
        $this->em->flush();
    }

    /** Annulation par le client, depuis son lien de suivi, avant l'heure */
    public function cancelByCustomer(Reservation $reservation): void
    {
        if (!\in_array($reservation->getStatus(), [Reservation::PENDING, Reservation::CONFIRMED], true) || $reservation->getStartsAt() <= self::now()) {
            throw new BusinessRuleException(['Cette réservation ne peut plus être annulée en ligne : appelez l\'établissement.']);
        }
        $reservation->setStatus(Reservation::CANCELLED, null, 'Annulée par le client');
        $this->em->flush();
        // L'équipe est prévenue tout de suite : la table se libère
        $team = array_values(array_filter($this->em->getRepository(User::class)->findBy(['cafe' => $reservation->getCafe()]),
            static fn (User $u) => \in_array($u->getRole(), [AccountRole::Owner, AccountRole::Manager], true) && $u->isActive()));
        $this->push->notify($team, sprintf('Réservation annulée par le client : %s', $reservation->getCustomerName()),
            sprintf('%d personne(s), le %s à %s. La table est libre.', $reservation->getPartySize(), $reservation->getStartsAt()->format('d/m'), $reservation->getStartsAt()->format('H:i')),
            '/app/reservations', 'reservation-'.$reservation->getId());
    }

    /**
     * Le client change l'heure ou le nombre de personnes depuis sa page, jusqu'à 2 heures avant.
     * La réservation repasse « à confirmer » (sans table) et l'équipe est prévenue.
     */
    public function changeByCustomer(Reservation $reservation, ?\DateTimeImmutable $startsAt, int $partySize): void
    {
        $now = self::now();
        if (!\in_array($reservation->getStatus(), [Reservation::PENDING, Reservation::CONFIRMED], true) || $reservation->getStartsAt() <= $now->modify('+2 hours')) {
            throw new BusinessRuleException(['Cette réservation ne peut plus être changée en ligne : appelez l\'établissement.']);
        }
        $cafe = $reservation->getCafe();
        $settings = $cafe->getReservationSettings();
        if ($partySize < 1 || $partySize > $settings['maxPartySize']) {
            throw new BusinessRuleException([sprintf('Nombre de personnes : de 1 à %d. Pour un groupe plus grand, appelez l\'établissement.', $settings['maxPartySize'])]);
        }
        if (null === $startsAt) {
            throw new BusinessRuleException(['Choisissez la date et l\'heure.']);
        }
        $hours = self::hoursFor($cafe, $startsAt) ?? throw new BusinessRuleException(['L\'établissement est fermé ce jour-là : choisissez un autre jour.']);
        [$settings['openFrom'], $settings['openTo']] = $hours;
        $startsAt = self::serviceTime($settings['openFrom'], $settings['openTo'], $startsAt);
        if ($startsAt < $now->modify(sprintf('+%d minutes', $settings['noticeMinutes']))) {
            throw new BusinessRuleException([sprintf('Réservez au moins %s à l\'avance, ou appelez l\'établissement.', self::duration($settings['noticeMinutes']))]);
        }
        if ($startsAt > $now->setTime(23, 59)->modify(sprintf('+%d days', $settings['daysAhead']))) {
            throw new BusinessRuleException([sprintf('Réservation possible jusqu\'à %d jours à l\'avance.', $settings['daysAhead'])]);
        }
        if (!self::isOpenAt($settings['openFrom'], $settings['openTo'], $startsAt)) {
            throw new BusinessRuleException([sprintf('Réservations de %s à %s.', $settings['openFrom'], $settings['openTo'])]);
        }
        $others = array_values(array_filter($this->around($cafe, $startsAt), static fn (Reservation $r) => $r !== $reservation));
        if (!$this->hasRoom($cafe, $startsAt, $partySize, $others)) {
            throw new BusinessRuleException(['Complet à cette heure-là : choisissez une autre heure ou appelez l\'établissement.']);
        }
        $before = sprintf('%d pers. le %s à %s', $reservation->getPartySize(), $reservation->getStartsAt()->format('d/m'), $reservation->getStartsAt()->format('H:i'));
        $kept = $reservation->isTableChosen() ? $this->stillFits($reservation, $partySize, $startsAt, $others) : [];
        try {
            $this->em->wrapInTransaction(function () use ($reservation, $partySize, $startsAt, $before, $kept): void {
                $reservation->update($reservation->getCustomerName(), $reservation->getPhone(), $partySize, $startsAt, $reservation->getDurationMinutes(), $reservation->getNote());
                if ([] === $kept) {
                    $reservation->setDiningTable(null);
                } else {
                    // Table choisie par le client, encore libre à la nouvelle heure : elle le suit
                    $this->assignMany($reservation, $kept);
                }
                $reservation->setStatus(Reservation::PENDING, null, 'Changée par le client (avant : '.$before.')');
                $reservation->resetReminder();
                $this->em->flush();
            });
        } catch (TableTaken) {
            throw new BusinessRuleException(['Votre table vient d\'être prise à cette heure-là : choisissez une autre heure.']);
        }
        $team = array_values(array_filter($this->em->getRepository(User::class)->findBy(['cafe' => $cafe]),
            static fn (User $u) => \in_array($u->getRole(), [AccountRole::Owner, AccountRole::Manager], true) && $u->isActive()));
        $this->push->notify($team, sprintf('Réservation changée par le client : %s', $reservation->getCustomerName()),
            sprintf('Maintenant %d personne(s), le %s à %s (avant : %s). Touchez pour la confirmer.', $partySize, $startsAt->format('d/m'), $startsAt->format('H:i'), $before),
            '/app/reservations', 'reservation-'.$reservation->getId());
    }

    /**
     * Tables choisies par le client, si elles sont encore libres et assez grandes après son changement ; sinon aucune.
     *
     * @param list<Reservation> $others
     *
     * @return list<DiningTable>
     */
    private function stillFits(Reservation $reservation, int $partySize, \DateTimeImmutable $startsAt, array $others): array
    {
        $end = $startsAt->modify(sprintf('+%d minutes', $reservation->getDurationMinutes()));
        $ids = $reservation->getTableIds();
        foreach ($others as $other) {
            if ($other->holdsTable() && $other->overlaps($startsAt, $end) && [] !== array_intersect($ids, $other->getTableIds())) {
                return [];
            }
        }
        $tables = [];
        $seats = 0;
        foreach ($ids as $id) {
            $table = $this->em->find(DiningTable::class, $id);
            if (null === $table || !$table->isActive()) {
                return [];
            }
            $tables[] = $table;
            $seats = null === $seats || null === $table->getSeats() ? null : $seats + $table->getSeats();
        }

        return null !== $seats && $seats < $partySize ? [] : $tables;
    }

    /**
     * Tables à proposer au client pour un jour, une heure et un groupe ; null si le choix n'est pas ouvert ou l'heure impossible.
     *
     * @return array<string, mixed>|null
     */
    public function tableChoice(Cafe $cafe, \DateTimeImmutable $at, int $partySize): ?array
    {
        $settings = $cafe->getReservationSettings();
        $hours = self::hoursFor($cafe, $at);
        if (null === $hours || $partySize < 1 || $partySize > $settings['maxPartySize'] || !$this->room->offersChoice($cafe)) {
            return null;
        }
        $start = self::serviceTime($hours[0], $hours[1], $at);
        if (!self::isOpenAt($hours[0], $hours[1], $start)) {
            return null;
        }

        return $this->room->choice($cafe, $partySize, $this->around($cafe, $start), $start, $start->modify(sprintf('+%d minutes', $settings['durationMinutes'])));
    }

    /**
     * La salle à une heure donnée, pour l'équipe : chaque table et la réservation qui l'empêche d'être prise à cette heure.
     *
     * @return array<int, Reservation>
     */
    public function holdersAt(Cafe $cafe, \DateTimeImmutable $at): array
    {
        $end = $at->modify(sprintf('+%d minutes', $cafe->getReservationSettings()['durationMinutes']));
        $around = $this->around($cafe, $at);
        usort($around, static fn (Reservation $a, Reservation $b) => $a->getStartsAt() <=> $b->getStartsAt());
        $held = [];
        foreach ($around as $r) {
            if ($r->holdsTable() && $r->overlaps($at, $end)) {
                foreach ($r->getTableIds() as $id) {
                    $held[$id] ??= $r;
                }
            }
        }

        return $held;
    }

    /**
     * Rappels envoyés tout seuls, environ 3 heures avant : notification sur le téléphone du client
     * (s'il l'a acceptée sur sa page) et WhatsApp si un modèle de rappel est réglé (WHATSAPP_TEMPLATE_RAPPEL).
     * Une réservation n'est rappelée qu'une fois ; sans aucun moyen d'envoi, le bouton manuel reste.
     *
     * @return int rappels envoyés
     */
    public function sendAutomaticReminders(Cafe $cafe, string $baseUrl, \App\Service\Summary\WhatsAppClient $whatsApp): int
    {
        if (!$cafe->hasFeature(Feature::Reservations) || !($cafe->getReservationSettings()['autoReminders'] ?? true)) {
            return 0;
        }
        $sent = 0;
        foreach ($this->remindersDue($cafe) as $r) {
            $url = rtrim($baseUrl, '/').'/menu/'.$cafe->getMenuToken().'/reservations/'.$r->getTrackingToken();
            $done = $this->push->notifyReservation($r, sprintf('Rappel : %s vous attend à %s', $cafe->getName(), $r->getStartsAt()->format('H:i')),
                sprintf('%d personne(s). Touchez pour confirmer votre venue ou annuler.', $r->getPartySize()), $url) > 0;
            $phone = \App\Service\Summary\WhatsAppClient::normalizePhone($r->getPhone());
            if (null !== $phone && $whatsApp->configured('WHATSAPP_TEMPLATE_RAPPEL')) {
                $done = $whatsApp->sendTemplate($phone, [$r->getCustomerName(), $cafe->getName(), $r->getStartsAt()->format('d/m/Y à H:i'), (string) $r->getPartySize(), $url], 'WHATSAPP_TEMPLATE_RAPPEL')['ok'] || $done;
            }
            if ($done) {
                $r->markReminded();
                ++$sent;
            }
        }
        $this->em->flush();

        return $sent;
    }

    /** @return list<Reservation> réservations du jour, par heure */
    public function forDay(Cafe $cafe, \DateTimeImmutable $day): array
    {
        return $this->em->createQuery('SELECT r FROM App\Entity\Reservation r WHERE r.cafe = :cafe AND r.startsAt >= :from AND r.startsAt < :to ORDER BY r.startsAt ASC, r.id ASC')
            ->setParameters(['cafe' => $cafe, 'from' => $day->setTime(0, 0), 'to' => $day->setTime(0, 0)->modify('+1 day')])->getResult();
    }

    /** @return list<Reservation> demandes à confirmer, à venir */
    /**
     * Réservation retrouvée par le QR code du client (lien de suivi) ou par son code d'arrivée tapé à la main.
     */
    public function findByCode(Cafe $cafe, string $input): ?Reservation
    {
        $repository = $this->em->getRepository(Reservation::class);
        // Le lien de suivi contient aussi le code de la carte du café : le code de la réservation est le dernier
        if (preg_match_all('/[0-9a-f]{32}/i', $input, $m)) {
            $r = $repository->findOneBy(['trackingToken' => strtolower(end($m[0]))]);

            return null !== $r && $r->getCafe() === $cafe ? $r : null;
        }
        $code = strtolower((string) preg_replace('/[^0-9a-z]/i', '', $input));
        if (!preg_match('/^[0-9a-f]{8}$/', $code)) {
            return null;
        }
        $found = $repository->createQueryBuilder('r')
            ->andWhere('r.cafe = :cafe')->andWhere('r.trackingToken LIKE :code')
            ->setParameter('cafe', $cafe)->setParameter('code', $code.'%')
            ->orderBy('r.startsAt', 'DESC')->setMaxResults(2)->getQuery()->getResult();

        return 1 === \count($found) ? $found[0] : null;
    }

    /**
     * Ce que l'accueil doit savoir avant d'installer le client : mauvais jour, réservation annulée…
     *
     * @return list<string>
     */
    public function checkInWarnings(Reservation $r): array
    {
        $now = self::now();
        $warnings = [];
        $status = $r->getStatus();
        if (Reservation::PENDING === $status) {
            $warnings[] = 'Cette demande n\'a pas encore été confirmée.';
        } elseif (Reservation::ARRIVED === $status) {
            $warnings[] = 0 === $r->getRemainingGuests()
                ? sprintf('Complet : les %d personnes de cette réservation sont déjà entrées. Personne d\'autre ne peut entrer avec ce QR code.', $r->getPartySize())
                : sprintf('Déjà %d personne(s) entrée(s) sur %d : il reste %d place(s).', $r->getArrivedGuests(), $r->getPartySize(), $r->getRemainingGuests());
        } elseif (!\in_array($status, Reservation::HOLDING, true)) {
            $warnings[] = sprintf('Attention : réservation %s.', mb_strtolower($r->getStatusLabel()));
        }
        $minutes = (int) round(($r->getStartsAt()->getTimestamp() - $now->getTimestamp()) / 60);
        if ($r->getStartsAt()->format('Y-m-d') !== $now->format('Y-m-d') && abs($minutes) > 6 * 60) {
            $warnings[] = sprintf('Cette réservation est pour le %s à %s, pas pour aujourd\'hui.', $r->getStartsAt()->format('d/m/Y'), $r->getStartsAt()->format('H:i'));
        } elseif ($minutes > 60) {
            $warnings[] = sprintf('Le client est en avance : réservation à %s.', $r->getStartsAt()->format('H:i'));
        } elseif ($minutes < -45) {
            $warnings[] = sprintf('Le client est en retard : réservation à %s.', $r->getStartsAt()->format('H:i'));
        }

        return $warnings;
    }

    /**
     * Places encore libres en ligne : couverts présents sur le créneau (réservations qui le chevauchent)
     * + le nouveau groupe ≤ « couverts au plus en même temps » (0 : pas de limite).
     */
    public function hasRoom(Cafe $cafe, \DateTimeImmutable $startsAt, int $partySize, ?array $day = null): bool
    {
        $settings = $cafe->getReservationSettings();
        $max = (int) $settings['maxCovers'];
        if ($max <= 0) {
            return true;
        }
        $end = $startsAt->modify(sprintf('+%d minutes', $settings['durationMinutes']));
        $day ??= $this->around($cafe, $startsAt);
        $covers = $pending = 0;
        foreach ($day as $r) {
            if ($r->holdsTable() && $r->overlaps($startsAt, $end)) {
                Reservation::PENDING === $r->getStatus() ? $pending += $r->getPartySize() : $covers += $r->getPartySize();
            }
        }
        // Les demandes pas encore confirmées (numéro non vérifié) ne bloquent au plus que la moitié des places :
        // quelques fausses demandes ne suffisent plus à afficher « complet » toute la soirée
        $covers += min($pending, intdiv($max, 2));

        return $covers + $partySize <= $max;
    }

    /**
     * Heures pleines d'un jour de service pour un groupe (formulaire en ligne).
     *
     * @param list<string> $times heures proposées « HH:MM »
     *
     * @return list<string>
     */
    public function fullTimes(Cafe $cafe, \DateTimeImmutable $day, array $times, int $partySize): array
    {
        if ((int) $cafe->getReservationSettings()['maxCovers'] <= 0) {
            return [];
        }
        $settings = $cafe->getReservationSettings();
        $reservations = $this->around($cafe, $day->setTime(12, 0), 36);
        $full = [];
        foreach ($times as $t) {
            [$h, $m] = array_map('intval', explode(':', $t));
            $at = self::serviceTime($settings['openFrom'], $settings['openTo'], $day->setTime($h, $m));
            if (!$this->hasRoom($cafe, $at, max(1, $partySize), $reservations)) {
                $full[] = $t;
            }
        }

        return $full;
    }

    /** @return list<Reservation> réservations autour d'une heure (± $hours heures) */
    private function around(Cafe $cafe, \DateTimeImmutable $at, int $hours = 12): array
    {
        return $this->em->createQuery('SELECT r FROM App\Entity\Reservation r WHERE r.cafe = :cafe AND r.startsAt >= :from AND r.startsAt < :to')
            ->setParameters(['cafe' => $cafe, 'from' => $at->modify(sprintf('-%d hours', $hours)), 'to' => $at->modify(sprintf('+%d hours', $hours))])->getResult();
    }

    /**
     * Fiche du client, par numéro de téléphone : venues passées et « pas venu ».
     *
     * @param list<Reservation> $reservations
     *
     * @return array<string, array{visits: int, noShows: int, tag: ?string}> par numéro normalisé
     */
    public function customers(Cafe $cafe, array $reservations): array
    {
        $phones = [];
        foreach ($reservations as $r) {
            foreach (self::phoneVariants(self::normalizePhone($r->getPhone())) as $v) {
                $phones[$v] = true;
            }
        }
        if ([] === $phones) {
            return [];
        }
        $rows = $this->em->createQuery('SELECT r.phone, r.status, COUNT(r.id) AS n FROM App\Entity\Reservation r WHERE r.cafe = :cafe AND r.phone IN (:phones) AND r.status IN (:statuses) GROUP BY r.phone, r.status')
            ->setParameters(['cafe' => $cafe, 'phones' => array_keys($phones), 'statuses' => [Reservation::ARRIVED, Reservation::LEFT, Reservation::NO_SHOW]])->getArrayResult();
        $out = [];
        foreach ($rows as $row) {
            $key = self::normalizePhone($row['phone']);
            $out[$key] ??= ['visits' => 0, 'noShows' => 0, 'tag' => null];
            $out[$key][Reservation::NO_SHOW === $row['status'] ? 'noShows' : 'visits'] += (int) $row['n'];
        }
        foreach ($out as &$c) {
            $c['tag'] = self::customerTag($c['visits'], $c['noShows']);
        }

        return $out;
    }

    /** « À risque » : deux absences, ou une absence sans aucune venue ; « Habitué » : trois venues ou plus */
    public static function customerTag(int $visits, int $noShows): ?string
    {
        if ($noShows >= 2 || ($noShows >= 1 && 0 === $visits)) {
            return 'risk';
        }

        return $visits >= 3 ? 'regular' : null;
    }

    /** @return list<Reservation> réservations d'un même numéro, les plus récentes d'abord */
    public function ofCustomer(Cafe $cafe, string $phone): array
    {
        return $this->em->createQuery('SELECT r FROM App\Entity\Reservation r WHERE r.cafe = :cafe AND r.phone IN (:phones) ORDER BY r.startsAt DESC')
            ->setParameters(['cafe' => $cafe, 'phones' => self::phoneVariants(self::normalizePhone($phone))])->setMaxResults(50)->getResult();
    }

    /** @return list<Reservation> réservations confirmées des 3 prochaines heures, rappel pas encore envoyé */
    public function remindersDue(Cafe $cafe): array
    {
        $now = self::now();

        return $this->em->createQuery('SELECT r FROM App\Entity\Reservation r WHERE r.cafe = :cafe AND r.status = :status AND r.remindedAt IS NULL AND r.customerConfirmedAt IS NULL AND r.startsAt > :now AND r.startsAt <= :until ORDER BY r.startsAt ASC')
            ->setParameters(['cafe' => $cafe, 'status' => Reservation::CONFIRMED, 'now' => $now, 'until' => $now->modify('+3 hours')])->getResult();
    }

    /** Le client confirme sa venue depuis sa page (bouton du rappel) */
    public function confirmByCustomer(Reservation $reservation): void
    {
        if (Reservation::CONFIRMED !== $reservation->getStatus() || $reservation->getStartsAt() <= self::now()->modify('-30 minutes')) {
            throw new BusinessRuleException(['Cette réservation ne peut plus être confirmée en ligne : appelez l\'établissement.']);
        }
        $reservation->confirmByCustomer();
        $this->em->flush();
    }

    /**
     * Demandes en ligne jamais traitées dont l'heure est passée : refusées d'office,
     * pour ne plus compter dans le carnet ; le client le voit sur sa page de suivi.
     */
    public function expireStale(Cafe $cafe): void
    {
        $this->anonymizeOld($cafe);
        $stale = $this->em->createQuery('SELECT r FROM App\Entity\Reservation r WHERE r.cafe = :cafe AND r.status = :status AND r.startsAt < :now')
            ->setParameters(['cafe' => $cafe, 'status' => Reservation::PENDING, 'now' => self::now()])->getResult();
        foreach ($stale as $r) {
            $r->setStatus(Reservation::REFUSED, null, self::EXPIRED_REASON);
        }
        if ([] !== $stale) {
            $this->em->flush();
        }
    }

    public const EXPIRED_REASON = 'Demande non confirmée à temps.';

    public function pending(Cafe $cafe): array
    {
        $this->expireStale($cafe);
        return $this->em->createQuery('SELECT r FROM App\Entity\Reservation r WHERE r.cafe = :cafe AND r.status = :status AND r.startsAt >= :from ORDER BY r.startsAt ASC')
            ->setParameters(['cafe' => $cafe, 'status' => Reservation::PENDING, 'from' => self::now()])->getResult();
    }

    /** @return array<int, Reservation> table => réservation qui la garde maintenant (ou dans HOLD_BEFORE minutes) */
    public function heldTables(Cafe $cafe): array
    {
        $now = self::now();
        $held = [];
        $candidates = $this->em->createQuery('SELECT r FROM App\Entity\Reservation r WHERE r.cafe = :cafe AND r.diningTable IS NOT NULL AND r.status IN (:statuses) AND r.startsAt <= :soon AND r.startsAt >= :since ORDER BY r.startsAt ASC')
            ->setParameters(['cafe' => $cafe, 'statuses' => [Reservation::CONFIRMED, Reservation::ARRIVED], 'soon' => $now->modify(sprintf('+%d minutes', self::HOLD_BEFORE)), 'since' => $now->modify('-1 day')])->getResult();
        foreach ($candidates as $r) {
            if ($r->getEndsAt() > $now) {
                foreach ($r->getTableIds() as $id) {
                    $held[$id] ??= $r;
                }
            }
        }

        return $held;
    }

    /**
     * Plusieurs tables réunies pour un grand groupe : la première est la table principale.
     *
     * @param list<DiningTable> $tables
     */
    public function setTables(Reservation $reservation, array $tables): void
    {
        if (!$reservation->holdsTable()) {
            throw new BusinessRuleException(['Cette réservation est terminée.']);
        }
        $this->em->wrapInTransaction(function () use ($reservation, $tables): void {
            $this->assignMany($reservation, $tables);
            $this->em->flush();
        });
    }

    /**
     * Garde les tables réunies quand la table principale ne change pas. Une autre table, ou aucune, les libère.
     */
    private function assignKeepingJoined(Reservation $reservation, ?DiningTable $table): void
    {
        $extra = $reservation->getExtraTableIds();
        if (null === $table || [] === $extra || $reservation->getDiningTable() !== $table) {
            $this->assign($reservation, $table);

            return;
        }
        $tables = [$table];
        foreach ($extra as $id) {
            $joined = $this->em->find(DiningTable::class, $id);
            if (null === $joined || !$joined->isActive()) {
                throw new BusinessRuleException([sprintf('%s n\'est plus en service : choisissez de nouveau les tables de cette réservation (bouton « Table »).', $joined?->getDisplayName() ?? 'Une des tables réunies')]);
            }
            $tables[] = $joined;
        }
        $this->assignMany($reservation, $tables);
    }

    /** @param list<DiningTable> $tables */
    private function assignMany(Reservation $reservation, array $tables): void
    {
        // Une table envoyée deux fois ne compte qu'une fois ses places
        $byId = [];
        foreach (array_filter($tables) as $table) {
            $byId[$table->getId()] = $table;
        }
        $tables = array_values($byId);
        if (\count($tables) <= 1) {
            $this->assign($reservation, $tables[0] ?? null);

            return;
        }
        if (\count($tables) > 6) {
            throw new BusinessRuleException(['6 tables au plus pour une réservation.']);
        }
        // Verrous toujours pris dans le même ordre : deux réservations simultanées s'attendent au lieu de se bloquer
        $ordered = $tables;
        usort($ordered, static fn (DiningTable $a, DiningTable $b) => $a->getId() <=> $b->getId());
        $seats = 0;
        foreach ($ordered as $table) {
            $this->hold($reservation, $table);
            $seats = null === $seats || null === $table->getSeats() ? null : $seats + $table->getSeats();
        }
        if (null !== $seats && $reservation->getPartySize() > $seats) {
            throw new BusinessRuleException([sprintf('Ces tables ont %d places pour %d personnes : ajoutez une table.', $seats, $reservation->getPartySize())]);
        }
        $ids = array_map(static fn (DiningTable $t) => $t->getId(), $tables);
        foreach ($this->around($reservation->getCafe(), $reservation->getStartsAt()) as $other) {
            if ($other === $reservation || !$other->holdsTable() || !$other->overlaps($reservation->getStartsAt(), $reservation->getEndsAt())) {
                continue;
            }
            foreach (array_intersect($ids, $other->getTableIds()) as $taken) {
                $name = array_values(array_filter($tables, static fn (DiningTable $t) => $t->getId() === $taken))[0]->getDisplayName();
                throw new TableTaken([sprintf('%s est déjà réservée de %s à %s (%s).', $name, $other->getStartsAt()->format('H:i'), $other->getEndsAt()->format('H:i'), $other->getCustomerName())]);
            }
        }
        $reservation->setDiningTable($tables[0]);
        $reservation->setExtraTableIds(\array_slice($ids, 1));
    }

    /** Prend le verrou de la table et relit son état : retirée ou bloquée à l'instant, elle ne se réserve plus. */
    private function hold(Reservation $reservation, DiningTable $table): void
    {
        $this->em->refresh($table, LockMode::PESSIMISTIC_WRITE);
        if ($table->getCafe() !== $reservation->getCafe() || !$table->isActive()) {
            throw new BusinessRuleException(['Table introuvable.']);
        }
        if ($table->isBlocked() && !\in_array($table->getId(), $reservation->getTableIds(), true)) {
            throw new BusinessRuleException([sprintf('%s est bloquée : débloquez-la d\'abord, ou choisissez une autre table.', $table->getDisplayName())]);
        }
    }

    private function assign(Reservation $reservation, ?DiningTable $table): void
    {
        if (null !== $table) {
            // Verrou sur la table : deux réservations simultanées ne prennent pas le même créneau
            $this->hold($reservation, $table);
            if (null !== $table->getSeats() && $reservation->getPartySize() > $table->getSeats()) {
                throw new BusinessRuleException([sprintf('%s a %d places pour %d personnes : choisissez une plus grande table, ou plusieurs tables à réunir.', $table->getDisplayName(), $table->getSeats(), $reservation->getPartySize())]);
            }
            $others = $this->em->getRepository(Reservation::class)->findBy(['diningTable' => $table]);
            // Et celles qui la gardent comme table réunie à une autre
            foreach ($this->around($reservation->getCafe(), $reservation->getStartsAt()) as $other) {
                if (\in_array($table->getId(), $other->getExtraTableIds(), true)) {
                    $others[] = $other;
                }
            }
            foreach ($others as $other) {
                if ($other !== $reservation && $other->holdsTable() && $other->overlaps($reservation->getStartsAt(), $reservation->getEndsAt())) {
                    throw new TableTaken([sprintf('%s est déjà réservée de %s à %s (%s).', $table->getDisplayName(), $other->getStartsAt()->format('H:i'), $other->getEndsAt()->format('H:i'), $other->getCustomerName())]);
                }
            }
        }
        $reservation->setDiningTable($table);
        $reservation->setExtraTableIds([]);
    }

    /** @return array{string, string, int, \DateTimeImmutable, int} */
    private function checkStaff(Cafe $cafe, string $name, string $phone, int $partySize, ?\DateTimeImmutable $startsAt, ?string $note, ?int $duration, ?Reservation $current = null): array
    {
        [$name, $phone] = $this->checkPerson($name, $phone);
        if ($partySize < 1 || $partySize > self::STAFF_MAX_PARTY) {
            throw new BusinessRuleException([sprintf('Nombre de personnes : de 1 à %d.', self::STAFF_MAX_PARTY)]);
        }
        if (null === $startsAt) {
            throw new BusinessRuleException(['Choisissez la date et l\'heure.']);
        }
        $earliest = self::now()->setTime(0, 0);
        if ($startsAt < $earliest && (null === $current || $current->getStartsAt() != $startsAt)) {
            throw new BusinessRuleException(['La date est déjà passée.']);
        }
        if ($startsAt > self::now()->modify('+1 year')) {
            throw new BusinessRuleException(['Date trop lointaine : un an au plus.']);
        }
        $duration ??= $current?->getDurationMinutes() ?? $cafe->getReservationSettings()['durationMinutes'];
        if ($duration < 15 || $duration > 600) {
            throw new BusinessRuleException(['Durée : de 15 minutes à 10 heures.']);
        }
        if (null !== $note && mb_strlen($note) > 200) {
            throw new BusinessRuleException(['Remarque trop longue : 200 caractères au plus.']);
        }

        return [$name, $phone, $partySize, $startsAt, $duration];
    }

    /** @return array{string, string} */
    private function checkPerson(string $name, string $phone): array
    {
        $name = trim(preg_replace('/\s+/u', ' ', $name) ?? '');
        if (mb_strlen($name) < 2 || mb_strlen($name) > 80) {
            throw new BusinessRuleException(['Indiquez le nom (2 à 80 caractères).']);
        }
        $phone = self::normalizePhone($phone);
        if (1 !== preg_match('/^\+?\d{8,15}$/', $phone)) {
            throw new BusinessRuleException(['Numéro de téléphone attendu : 8 chiffres (ou +216 suivi de 8 chiffres).']);
        }

        return [$name, $phone];
    }

    /** Un même numéro tunisien s'écrit d'une seule façon : « +216 20 123 456 », « 0021620123456 » → « 20123456 » */
    public static function normalizePhone(string $phone): string
    {
        $phone = preg_replace('/[\s.\-()\/]/', '', $phone) ?? '';
        if (str_starts_with($phone, '00')) {
            $phone = '+'.substr($phone, 2);
        }
        if (1 === preg_match('/^\+?216(\d{8})$/', $phone, $m)) {
            return $m[1];
        }

        return $phone;
    }

    /** @return list<string> écritures d'un numéro tunisien, y compris celles enregistrées avant la normalisation */
    private static function phoneVariants(string $phone): array
    {
        return 1 === preg_match('/^\d{8}$/', $phone) ? [$phone, '+216'.$phone, '216'.$phone, '00216'.$phone] : [$phone];
    }

    /**
     * Heures d'ouverture « 12:00 » à « 23:00 » ; « 18:00 » à « 01:00 » passe minuit.
     * Arrivée acceptée de l'ouverture jusqu'à LAST_ARRIVAL_BEFORE_CLOSING minutes avant la fermeture.
     */
    /**
     * Heures d'ouverture d'un jour de service : null si fermé (jour de repos, date fermée) ;
     * pendant le Ramadan, les heures du Ramadan si elles sont réglées.
     *
     * @return array{0: string, 1: string}|null
     */
    public static function hoursFor(Cafe $cafe, \DateTimeInterface $day): ?array
    {
        $s = $cafe->getReservationSettings();
        if (\in_array((int) $day->format('N'), array_map('intval', (array) $s['closedWeekdays']), true) || \in_array($day->format('Y-m-d'), (array) $s['closedDates'], true)) {
            return null;
        }
        $ramadan = \App\Service\Analytics\TunisianCalendar::RAMADAN[(int) $day->format('Y')] ?? null;
        if (null !== $s['ramadanFrom'] && null !== $s['ramadanTo'] && null !== $ramadan && $day->format('Y-m-d') >= $ramadan[0] && $day->format('Y-m-d') <= $ramadan[1]) {
            return [(string) $s['ramadanFrom'], (string) $s['ramadanTo']];
        }

        return [(string) $s['openFrom'], (string) $s['openTo']];
    }

    /** Couverts déjà réservés (confirmés ou à confirmer) sur le créneau, et la limite réglée (0 = pas de limite) */
    public function coversAt(Cafe $cafe, \DateTimeImmutable $startsAt, ?Reservation $except = null): array
    {
        $settings = $cafe->getReservationSettings();
        $end = $startsAt->modify(sprintf('+%d minutes', $settings['durationMinutes']));
        $covers = 0;
        foreach ($this->around($cafe, $startsAt) as $r) {
            if ($r !== $except && $r->holdsTable() && $r->overlaps($startsAt, $end)) {
                $covers += $r->getPartySize();
            }
        }

        return [$covers, (int) $settings['maxCovers']];
    }

    /** Avertissement sans blocage pour l'équipe : « 54 couverts sur 50 à 20:00 », ou jour fermé */
    public function staffWarning(Reservation $r): ?string
    {
        $cafe = $r->getCafe();
        $warnings = [];
        if (null === self::hoursFor($cafe, self::serviceDay($cafe, $r->getStartsAt()))) {
            $warnings[] = 'L\'établissement est normalement fermé ce jour-là.';
        }
        [$covers, $max] = $this->coversAt($cafe, $r->getStartsAt(), $r);
        $covers += $r->getPartySize();
        if ($max > 0 && $covers > $max) {
            $warnings[] = sprintf('Attention : %d couverts sur %d à %s.', $covers, $max, $r->getStartsAt()->format('H:i'));
        }

        return [] === $warnings ? null : implode(' ', $warnings);
    }

    /**
     * Données personnelles : le nom et le numéro des réservations de plus de 12 mois sont effacés
     * (la réservation reste pour les chiffres, sans le client).
     */
    public function anonymizeOld(Cafe $cafe): int
    {
        return (int) $this->em->createQuery('UPDATE App\Entity\Reservation r SET r.customerName = :anon, r.phone = :nophone, r.note = NULL WHERE r.cafe = :cafe AND r.startsAt < :limit AND r.phone != :nophone')
            ->setParameters(['anon' => 'Client', 'nophone' => '', 'cafe' => $cafe, 'limit' => self::now()->modify('-'.self::KEEP_MONTHS.' months')])->execute();
    }

    /** Mois pendant lesquels le nom et le numéro du client sont gardés */
    public const KEEP_MONTHS = 12;

    /** Demandes en ligne en attente reçues en 24 h, au plus, par café */
    public const MAX_PENDING_PER_CAFE = 50;

    public static function isOpenAt(string $from, string $to, \DateTimeImmutable $at): bool
    {
        $offset = (self::minutes($at->format('H:i')) - self::minutes($from) + 1440) % 1440;

        return $offset <= self::lastArrivalOffset($from, $to);
    }

    /** Minutes entre l'ouverture et la dernière arrivée possible */
    public static function lastArrivalOffset(string $from, string $to): int
    {
        $length = (self::minutes($to) - self::minutes($from) + 1440) % 1440 ?: 1440;

        return max(0, $length - self::LAST_ARRIVAL_BEFORE_CLOSING);
    }

    /**
     * Date choisie = jour du service. Quand le service passe minuit, une heure d'après minuit
     * (avant l'ouverture) tombe le lendemain : samedi 00:30 → dimanche 00:30.
     */
    public static function serviceTime(string $from, string $to, \DateTimeImmutable $at): \DateTimeImmutable
    {
        return $from > $to && $at->format('H:i') < $from ? $at->modify('+1 day') : $at;
    }

    /**
     * L'inverse : la date de la soirée d'une réservation (dimanche 00:30 → samedi, si le service du samedi passe minuit).
     */
    public static function serviceDay(Cafe $cafe, \DateTimeImmutable $startsAt): \DateTimeImmutable
    {
        $before = $startsAt->modify('-1 day');
        $hours = self::hoursFor($cafe, $before);
        $time = $startsAt->format('H:i');

        return null !== $hours && $hours[0] > $hours[1] && $time < $hours[0] && $time <= $hours[1] ? $before : $startsAt;
    }

    private static function minutes(string $hhmm): int
    {
        [$h, $m] = array_map('intval', explode(':', $hhmm));

        return $h * 60 + $m;
    }

    private static function duration(int $minutes): string
    {
        return $minutes < 60 ? sprintf('%d minutes', $minutes) : (0 === $minutes % 60 ? sprintf('%d heure%s', $minutes / 60, $minutes >= 120 ? 's' : '') : sprintf('%d minutes', $minutes));
    }

    /** Nouvelle demande en ligne : courriel au propriétaire et au gérant */
    private function notifyTeam(Reservation $r): void
    {
        $cafe = $r->getCafe();
        $text = sprintf(
            "Nouvelle demande de réservation :\n\n%s, %d personne(s)\nLe %s à %s\nTéléphone : %s%s%s\n\nOuvrez Mhasbi → Réservations pour la confirmer ou la refuser.",
            $r->getCustomerName(), $r->getPartySize(), $r->getStartsAt()->format('d/m/Y'), $r->getStartsAt()->format('H:i'), $r->getPhone(),
            [] === $r->getTableIds() ? '' : "\nTable choisie : ".implode(' + ', array_map(fn (int $id) => $this->em->find(DiningTable::class, $id)?->getDisplayName() ?? '?', $r->getTableIds())),
            null === $r->getNote() ? '' : "\nRemarque : ".$r->getNote(),
        );
        $team = [];
        foreach ($this->em->getRepository(User::class)->findBy(['cafe' => $cafe]) as $user) {
            if (\in_array($user->getRole(), [AccountRole::Owner, AccountRole::Manager], true) && $user->isActive()) {
                $team[] = $user;
                $this->mails->send($user->getEmail(), sprintf('%s – demande de réservation', $cafe->getName()), $text);
            }
        }
        // Notification sur le téléphone ou l'ordinateur : un appui ouvre les réservations pour confirmer
        $this->push->notify(
            $team,
            sprintf('Réservation à confirmer : %s', $r->getCustomerName()),
            sprintf('%d personne(s), le %s à %s. Touchez pour confirmer ou refuser.', $r->getPartySize(), $r->getStartsAt()->format('d/m'), $r->getStartsAt()->format('H:i')),
            '/app/reservations',
            'reservation-'.$r->getId(),
        );
    }
}
