<?php

namespace App\Service\Room;

use App\Api\Payload;
use App\Entity\Cafe;
use App\Entity\DiningTable;
use App\Entity\Employee;
use App\Entity\Reservation;
use App\Exception\BusinessRuleException;
use App\Repository\DiningTableRepository;
use App\Service\Orders\ExpressOrders;
use App\Service\Reservations\Reservations;
use Doctrine\DBAL\LockMode;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Plan de salle : tables placées librement, repères, et tables proposées au client qui réserve.
 *
 * Les positions sont en cases (0 à PLAN_SIZE), à un dixième près : pas de mètres, seule compte la place
 * des tables entre elles. Une table occupe la case dont (x, y) est le coin haut gauche.
 */
final class RoomPlan
{
    public const LANDMARKS = ['entrance', 'bar', 'kitchen', 'terrace', 'toilets', 'window'];
    private const NEAR = ['bar' => 'près du bar', 'entrance' => 'près de l\'entrée', 'window' => 'près de la fenêtre'];

    public const MAX_TABLES = 200;
    public const MAX_NUMBER = 999;
    /** Repères au plus sur chaque plan */
    private const MAX_LANDMARKS = 30;
    private const MAX_PLANS = 8;
    /** Deux tables plus proches que cela sont l'une sur l'autre */
    private const MIN_GAP = 0.4;

    public function __construct(
        private readonly EntityManagerInterface $em,
        private readonly DiningTableRepository $tables,
        private readonly ExpressOrders $orders,
        private readonly TableServers $servers,
    ) {
    }

    /**
     * Enregistre le plan du gérant, tout ou rien :
     * { tables: [{ id?, number, label?, x, y, seats, shape, rotated, online, serverId?, service?, plan? }], removed?: [id],
     *   landmarks?: [{ type, x, y, w, h, plan? }], plans?: [{ id, name, outdoor, walls?, facade? }] }.
     * walls : contour de la salle (RoomWalls), null pour l'enlever ; absent (ancienne application), il ne change pas.
     * Sans « plans », les plans restent les mêmes ; une table d'un plan retiré n'est pas perdue, elle est à replacer.
     * Une table active absente des deux listes ne change pas : un plan importé ne peut pas effacer une table par oubli.
     */
    public function save(Cafe $cafe, Payload $in): void
    {
        $rows = $in->list('tables');
        $removed = $in->ints('removed');
        $plans = $in->has('plans') ? self::plans($in->list('plans'), $cafe->getFloorPlans()) : $cafe->getFloorPlans();
        $planIds = array_column($plans, 'id');
        $landmarks = $in->has('landmarks') ? self::landmarks($in->list('landmarks'), $planIds) : null;

        $this->em->wrapInTransaction(function () use ($cafe, $rows, $removed, $landmarks, $plans, $planIds, $in): void {
            $this->lockPlan($cafe);
            $all = $byNumber = [];
            foreach ($this->tables->allFor($cafe) as $table) {
                $all[$table->getId()] = $table;
                $byNumber[$table->getNumber()] = $table;
            }
            foreach (array_unique($removed) as $id) {
                $table = $all[$id] ?? throw new BusinessRuleException(['Table introuvable.']);
                if ($table->isActive()) {
                    $this->retire($table);
                }
            }

            // Table demandée pour chaque ligne : l'existante, une ancienne du même numéro (son QR code revient), ou une nouvelle
            $wanted = [];
            foreach ($rows as $row) {
                $number = (int) $row->int('number', 0);
                if ($number < 1 || $number > self::MAX_NUMBER) {
                    throw new BusinessRuleException([sprintf('Numéro de table : de 1 à %d.', self::MAX_NUMBER)]);
                }
                if (isset($wanted[$number])) {
                    throw new BusinessRuleException([sprintf('Deux tables portent le numéro %d : changez-en une.', $number)]);
                }
                $id = $row->int('id');
                if (null !== $id && (!isset($all[$id]) || !$all[$id]->isActive())) {
                    throw new BusinessRuleException(['Une table de ce plan n\'existe plus : rouvrez le plan.']);
                }
                $wanted[$number] = [$row, null === $id ? null : $all[$id]];
            }
            $given = [];
            foreach ($wanted as [, $table]) {
                if (null !== $table && isset($given[$table->getId()])) {
                    throw new BusinessRuleException(['La même table est deux fois sur le plan.']);
                }
                if (null !== $table) {
                    $given[$table->getId()] = true;
                }
            }
            $free = max([self::MAX_NUMBER, ...array_keys($byNumber)]) + 1;
            $renumber = [];
            foreach ($wanted as $number => [$row, $table]) {
                $holder = $byNumber[$number] ?? null;
                if (null === $table) {
                    if (null !== $holder && !$holder->isActive()) {
                        $holder->setActive(true)->setBlocked(false);
                        $wanted[$number][1] = $holder;
                        continue;
                    }
                    if (null !== $holder && !isset($given[$holder->getId()])) {
                        throw new BusinessRuleException([sprintf('La table %d existe déjà.', $number)]);
                    }
                    $wanted[$number][1] = new DiningTable($cafe, $number);
                    continue;
                }
                if ($table->getNumber() !== $number) {
                    if (null !== $holder && $holder->isActive() && !isset($given[$holder->getId()])) {
                        throw new BusinessRuleException([sprintf('La table %d existe déjà.', $number)]);
                    }
                    if (null !== $holder && !$holder->isActive()) {
                        // Une ancienne table gardait ce numéro : elle en prend un hors plan, son historique reste
                        $renumber[] = [$holder, $free++];
                    }
                    $renumber[] = [$table, $number];
                }
            }
            // Deux tables peuvent échanger leur numéro : on libère d'abord tous les numéros concernés
            foreach ($renumber as [$table]) {
                $table->setNumber(-$table->getId());
            }
            $this->em->flush();
            foreach ($renumber as [$table, $number]) {
                $table->setNumber($number);
            }
            if ($in->has('plans')) {
                $cafe->setFloorPlans($plans);
                foreach ($all as $table) {
                    if (!\in_array($table->getPlan(), $planIds, true)) {
                        $table->setPlan(DiningTable::FIRST_PLAN)->placeAt(null, null);
                    }
                }
                $cafe->setFloorLandmarks(array_filter($cafe->getFloorLandmarks(), static fn (array $l) => \in_array($l['plan'] ?? DiningTable::FIRST_PLAN, $planIds, true)));
            }
            foreach ($wanted as [$row, $table]) {
                if ($row->has('plan')) {
                    $table->setPlan(self::knownPlan($row->int('plan'), $planIds));
                }
                $this->apply($table, $row);
                $this->em->persist($table);
                $this->applyServer($table, $row);
            }
            if (null !== $landmarks) {
                $cafe->setFloorLandmarks($landmarks);
            }
            $this->em->flush();

            $active = $this->tables->activeFor($cafe);
            if (\count($active) > self::MAX_TABLES) {
                throw new BusinessRuleException([sprintf('%d tables au plus.', self::MAX_TABLES)]);
            }
            self::assertApart($active);
        });
        // Les tables nouvelles ont maintenant un numéro interne : leur serveur se relit
        $this->servers->reset();
    }

    /** Un seul changement du plan à la fois par établissement (sans bloquer les réservations en cours). À appeler dans une transaction. */
    public function lockPlan(Cafe $cafe): void
    {
        $this->em->getConnection()->executeStatement('SELECT pg_advisory_xact_lock(4021, ?)', [$cafe->getId()]);
    }

    /** Table retirée du service : refusé tant qu'un client l'attend ou y est servi. */
    public function retire(DiningTable $table): void
    {
        $this->em->refresh($table, LockMode::PESSIMISTIC_WRITE);
        $next = $this->nextBooking($table);
        if (null !== $next) {
            throw new BusinessRuleException([sprintf('%s est réservée le %s à %s : changez d\'abord la table de cette réservation.', $table->getDisplayName(), $next->getStartsAt()->format('d/m'), $next->getStartsAt()->format('H:i'))]);
        }
        if ([] !== $this->orders->openBill($table)) {
            throw new BusinessRuleException([sprintf('%s a une addition en cours : encaissez-la avant de retirer la table.', $table->getDisplayName())]);
        }
        $table->setActive(false);
        $this->servers->release($table);
    }

    private function nextBooking(DiningTable $table): ?Reservation
    {
        foreach ($this->upcoming($table->getCafe()) as $r) {
            if (\in_array($table->getId(), $r->getTableIds(), true)) {
                return $r;
            }
        }

        return null;
    }

    /** @return list<Reservation> réservations avec table, en cours ou à venir */
    public function upcoming(Cafe $cafe): array
    {
        $now = Reservations::now();
        $rows = $this->em->createQuery('SELECT r FROM App\Entity\Reservation r WHERE r.cafe = :cafe AND r.diningTable IS NOT NULL AND r.status IN (:holding) AND r.startsAt >= :since ORDER BY r.startsAt ASC')
            ->setParameters(['cafe' => $cafe, 'holding' => Reservation::HOLDING, 'since' => $now->modify('-12 hours')])->getResult();

        return array_values(array_filter($rows, static fn (Reservation $r) => $r->getEndsAt() > $now));
    }

    private function apply(DiningTable $table, Payload $row): void
    {
        $x = $row->float('x');
        $y = $row->float('y');
        self::assertInside($x, $y);
        $table->placeAt(null === $x ? null : round($x, 2), null === $y ? null : round($y, 2));
        $seats = $row->int('seats');
        if (null !== $seats && ($seats < 0 || $seats > 99)) {
            throw new BusinessRuleException(['Nombre de places : de 1 à 99 (0 pour ne pas l\'indiquer).']);
        }
        $table->setSeats($seats);
        $table->draw($row->string('shape', null, 6), (bool) $row->bool('rotated', false));
        $table->setOnline((bool) $row->bool('online', true));
        if ($row->has('label')) {
            $table->setLabel($row->string('label', null, 40));
        }
    }

    /**
     * Serveur choisi en dessinant la table. Une version d'avant renvoie celui de chaque table sans qu'on y ait touché :
     * le même serveur, ou celui d'un autre service, ne change rien.
     */
    private function applyServer(DiningTable $table, Payload $row): void
    {
        if (!$row->has('serverId')) {
            return;
        }
        $server = $this->server($table->getCafe(), $row->int('serverId'));
        $service = $row->string('service', null, 10);
        if (null === $service && ($server === $this->servers->at($table) || (null !== $server && $this->servers->knows($table, $server)))) {
            return;
        }
        $this->servers->assign($table, $server, $service);
    }

    /**
     * Mise en place : { assignments: [{ tableId, serverId|null, service? }] } ; sans service, celui en cours.
     * Les tables non citées ne changent pas, et les ventes déjà faites restent à leur serveur.
     */
    public function assign(Cafe $cafe, Payload $in): void
    {
        $tables = [];
        foreach ($this->tables->activeFor($cafe) as $table) {
            $tables[$table->getId()] = $table;
        }
        $changes = [];
        foreach ($in->list('assignments') as $row) {
            $table = $tables[$row->int('tableId') ?? 0] ?? throw new BusinessRuleException(['Une table n\'existe plus : rouvrez la page.']);
            $changes[] = [$table, $this->server($cafe, $row->int('serverId')), $row->string('service', null, 10)];
        }
        foreach ($changes as [$table, $server, $service]) {
            $this->servers->assign($table, $server, $service);
        }
        $this->em->flush();
    }

    private function server(Cafe $cafe, ?int $id): ?Employee
    {
        if (null === $id) {
            return null;
        }

        return $this->em->getRepository(Employee::class)->findOneBy(['id' => $id, 'cafe' => $cafe, 'active' => true])
            ?? throw new BusinessRuleException(['Cette personne ne fait plus partie de l\'équipe : choisissez-en une autre.']);
    }

    public static function assertInside(?float $x, ?float $y): void
    {
        foreach ([$x, $y] as $v) {
            if (null !== $v && ($v < 0 || $v > DiningTable::PLAN_SIZE - 1)) {
                throw new BusinessRuleException([sprintf('Position attendue : de 0 à %d.', DiningTable::PLAN_SIZE - 1)]);
            }
        }
    }

    /** @param list<DiningTable> $tables */
    public static function assertApart(array $tables): void
    {
        $placed = array_values(array_filter($tables, static fn (DiningTable $t) => null !== $t->getPlanX()));
        foreach ($placed as $i => $a) {
            for ($j = $i + 1; $j < \count($placed); ++$j) {
                $b = $placed[$j];
                if ($a->getPlan() === $b->getPlan() && max(abs($a->getPlanX() - $b->getPlanX()), abs($a->getPlanY() - $b->getPlanY())) < self::MIN_GAP) {
                    throw new BusinessRuleException([sprintf('%s et %s sont au même endroit du plan : écartez-les.', $a->getDisplayName(), $b->getDisplayName())]);
                }
            }
        }
    }

    /**
     * @param list<Payload> $rows
     * @param list<array{id: int, name: string, outdoor: bool, walls?: list<array{float, float}>, facade?: bool}> $before
     *
     * @return non-empty-list<array{id: int, name: string, outdoor: bool, walls?: list<array{float, float}>, facade?: bool}>
     */
    private static function plans(array $rows, array $before): array
    {
        if (\count($rows) > self::MAX_PLANS) {
            throw new BusinessRuleException([sprintf('%d plans au plus.', self::MAX_PLANS)]);
        }
        $before = array_column($before, null, 'id');
        $out = [];
        foreach ($rows as $row) {
            $id = (int) $row->int('id', 0);
            $name = trim((string) $row->string('name', '', 30));
            if ($id < 1 || $id > 999 || isset($out[$id])) {
                throw new BusinessRuleException(['Plan inconnu : rouvrez le plan de salle.']);
            }
            if ('' === $name) {
                throw new BusinessRuleException(['Donnez un nom à chaque plan.']);
            }
            $out[$id] = ['id' => $id, 'name' => $name, 'outdoor' => (bool) $row->bool('outdoor', false)];
            $walls = $row->has('walls') ? ($row->isNull('walls') ? null : RoomWalls::check($row->points('walls'))) : ($before[$id]['walls'] ?? null);
            if (null !== $walls) {
                $out[$id]['walls'] = $walls;
            }
            if ($row->has('facade') ? $row->bool('facade') : ($before[$id]['facade'] ?? false)) {
                $out[$id]['facade'] = true;
            }
        }
        if (!isset($out[DiningTable::FIRST_PLAN])) {
            throw new BusinessRuleException(['Le premier plan ne peut pas être retiré.']);
        }

        return array_values($out);
    }

    /** @param list<int> $planIds */
    private static function knownPlan(?int $id, array $planIds): int
    {
        return \in_array($id, $planIds, true) ? $id : throw new BusinessRuleException(['Plan inconnu : rouvrez le plan de salle.']);
    }

    /**
     * @param list<Payload> $rows
     * @param list<int> $planIds
     *
     * @return list<array{type: string, x: float, y: float, w: float, h: float, plan: int}>
     */
    private static function landmarks(array $rows, array $planIds): array
    {
        $out = $perPlan = [];
        foreach ($rows as $row) {
            $plan = self::knownPlan($row->int('plan', DiningTable::FIRST_PLAN), $planIds);
            $perPlan[$plan] = ($perPlan[$plan] ?? 0) + 1;
            if ($perPlan[$plan] > self::MAX_LANDMARKS) {
                throw new BusinessRuleException([sprintf('%d repères au plus.', self::MAX_LANDMARKS)]);
            }
            $type = (string) $row->string('type', '', 10);
            if (!\in_array($type, self::LANDMARKS, true)) {
                throw new BusinessRuleException(['Repère inconnu.']);
            }
            $x = (float) $row->float('x', 0);
            $y = (float) $row->float('y', 0);
            self::assertInside($x, $y);
            $out[] = ['plan' => $plan, 'type' => $type, 'x' => round($x, 2), 'y' => round($y, 2),
                'w' => round(max(0.3, min(DiningTable::PLAN_SIZE - $x, (float) $row->float('w', 1))), 2),
                'h' => round(max(0.3, min(DiningTable::PLAN_SIZE - $y, (float) $row->float('h', 1))), 2)];
        }

        return $out;
    }

    /** @return array<string, mixed> dessin d'une table, sans rien dire de ses clients */
    public static function shapeJson(DiningTable $t): array
    {
        return ['id' => $t->getId(), 'number' => $t->getNumber(), 'name' => $t->getDisplayName(), 'plan' => $t->getPlan(), 'x' => $t->getPlanX(), 'y' => $t->getPlanY(),
            'seats' => $t->getSeats(), 'shape' => $t->getShape(), 'rotated' => $t->isRotated()];
    }

    /** Le client peut choisir sa table : réglage ouvert et au moins une table posée sur le plan */
    public function offersChoice(Cafe $cafe): bool
    {
        if (!$cafe->getReservationSettings()['chooseTable']) {
            return false;
        }
        foreach ($this->tables->activeFor($cafe) as $table) {
            if (null !== $table->getPlanX() && $table->isOnline()) {
                return true;
            }
        }

        return false;
    }

    /**
     * Ce que voit le client : chaque table libre, prise ou trop petite (jamais par qui), et les choix possibles.
     *
     * @param list<Reservation> $around réservations autour de l'heure demandée
     *
     * @return array{tables: list<array<string, mixed>>, options: list<array{ids: list<int>, label: string, seats: ?int, near: ?string}>, landmarks: list<array<string, mixed>>, plans: list<array{id: int, name: string, outdoor: bool}>} plans où une table est posée
     */
    public function choice(Cafe $cafe, int $partySize, array $around, \DateTimeImmutable $start, \DateTimeImmutable $end): array
    {
        $active = $this->tables->activeFor($cafe);
        $free = $this->freeOnline($active, $around, $start, $end);
        $options = $this->options($free, $partySize, $cafe->getFloorLandmarks());
        $inOption = array_fill_keys(array_merge([], ...array_column($options, 'ids')), true);
        $freeIds = array_fill_keys(array_map(static fn (DiningTable $t) => $t->getId(), $free), true);
        $tables = [];
        foreach ($active as $t) {
            if (null !== $t->getPlanX()) {
                $tables[] = self::shapeJson($t) + ['state' => isset($inOption[$t->getId()]) ? 'free' : (isset($freeIds[$t->getId()]) ? 'small' : 'taken')];
            }
        }

        $shown = array_column($tables, 'plan');
        $plans = array_values(array_filter($cafe->getFloorPlans(), static fn (array $p) => \in_array($p['id'], $shown, true)));

        return ['tables' => $tables, 'options' => $options, 'landmarks' => $cafe->getFloorLandmarks(), 'plans' => $plans];
    }

    /**
     * @param list<DiningTable> $tables
     * @param list<Reservation> $around
     *
     * @return list<DiningTable>
     */
    private function freeOnline(array $tables, array $around, \DateTimeImmutable $start, \DateTimeImmutable $end): array
    {
        $taken = [];
        foreach ($around as $r) {
            if ($r->holdsTable() && $r->overlaps($start, $end)) {
                foreach ($r->getTableIds() as $id) {
                    $taken[$id] = true;
                }
            }
        }

        return array_values(array_filter($tables, static fn (DiningTable $t) => $t->isOnline() && !$t->isBlocked() && !isset($taken[$t->getId()])));
    }

    /**
     * Une table assez grande ; à défaut, deux tables voisines réunies, comme le fait l'équipe.
     *
     * @param list<DiningTable> $free
     * @param list<array{type: string, x: float, y: float, w: float, h: float}> $landmarks
     *
     * @return list<array{ids: list<int>, label: string, seats: ?int, near: ?string}>
     */
    private function options(array $free, int $partySize, array $landmarks): array
    {
        $options = [];
        foreach ($free as $t) {
            if (null === $t->getSeats() || $t->getSeats() >= $partySize) {
                $options[] = ['ids' => [$t->getId()], 'label' => $t->getDisplayName(), 'seats' => $t->getSeats(), 'near' => self::near($t, $landmarks)];
            }
        }
        if ([] === $options) {
            foreach ($free as $i => $a) {
                for ($j = $i + 1; $j < \count($free); ++$j) {
                    $b = $free[$j];
                    if (null !== $a->getSeats() && null !== $b->getSeats() && $a->getSeats() + $b->getSeats() >= $partySize && self::sideBySide($a, $b)) {
                        $options[] = ['ids' => [$a->getId(), $b->getId()], 'label' => $a->getDisplayName().' + '.$b->getDisplayName(), 'seats' => $a->getSeats() + $b->getSeats(), 'near' => self::near($a, $landmarks)];
                    }
                }
            }
        }
        usort($options, static fn (array $a, array $b) => ($a['seats'] ?? 100) <=> ($b['seats'] ?? 100) ?: $a['ids'][0] <=> $b['ids'][0]);

        return $options;
    }

    /**
     * Tables demandées par le client, si elles font bien partie des choix proposés à cet instant.
     *
     * @param list<int> $ids
     * @param list<Reservation> $around
     *
     * @return list<DiningTable>
     */
    public function pick(Cafe $cafe, array $ids, int $partySize, array $around, \DateTimeImmutable $start, \DateTimeImmutable $end): array
    {
        if (!$this->offersChoice($cafe)) {
            throw new BusinessRuleException(['Le choix de la table n\'est pas ouvert : envoyez votre demande sans choisir de table.']);
        }
        $ids = array_values(array_unique($ids));
        sort($ids);
        $free = $this->freeOnline($this->tables->activeFor($cafe), $around, $start, $end);
        foreach ($this->options($free, $partySize, []) as $option) {
            $possible = $option['ids'];
            sort($possible);
            if ($possible === $ids) {
                return array_values(array_filter($free, static fn (DiningTable $t) => \in_array($t->getId(), $ids, true)));
            }
        }
        throw new BusinessRuleException([1 === \count($ids) ? 'Cette table n\'est plus libre à cette heure : choisissez-en une autre.' : 'Ces tables ne sont plus libres ensemble à cette heure : choisissez-en d\'autres.']);
    }

    private static function sideBySide(DiningTable $a, DiningTable $b): bool
    {
        if (null === $a->getPlanX() || null === $b->getPlanX() || $a->getPlan() !== $b->getPlan()) {
            return false;
        }
        $dx = abs($a->getPlanX() - $b->getPlanX());
        $dy = abs($a->getPlanY() - $b->getPlanY());

        return ($dy <= 0.6 && $dx <= 1.75) || ($dx <= 0.6 && $dy <= 1.75);
    }

    /** @param list<array{type: string, x: float, y: float, w: float, h: float}> $landmarks */
    private static function near(DiningTable $t, array $landmarks): ?string
    {
        if (null === $t->getPlanX()) {
            return null;
        }
        $x = $t->getPlanX() + 0.5;
        $y = $t->getPlanY() + 0.5;
        $best = null;
        $distance = 1.4;
        foreach ($landmarks as $l) {
            if (($l['plan'] ?? DiningTable::FIRST_PLAN) !== $t->getPlan()) {
                continue;
            }
            $d = hypot(max($l['x'] - $x, 0, $x - $l['x'] - $l['w']), max($l['y'] - $y, 0, $y - $l['y'] - $l['h']));
            if ('terrace' === $l['type'] && $d <= 0.0) {
                return 'en terrasse';
            }
            if (isset(self::NEAR[$l['type']]) && $d < $distance) {
                $best = self::NEAR[$l['type']];
                $distance = $d;
            }
        }

        return $best;
    }
}
