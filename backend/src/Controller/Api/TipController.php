<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\Employee;
use App\Entity\Shift;
use App\Entity\TipPool;
use App\Entity\User;
use App\Exception\BusinessRuleException;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\Routing\Attribute\Route;

/**
 * Pourboires : le gérant note le montant du pot, Mhasbi le partage entre les personnes qui ont travaillé
 * (selon les heures, ou à parts égales). Ce n'est pas l'argent de l'établissement : ni caisse, ni paie.
 */
#[Route('/api')]
final class TipController extends ApiController
{
    /** Parts arrondies à 100 millimes ; le reste va à la plus grosse part */
    private const STEP = 100;

    /** ?month=AAAA-MM : pots du mois et total de chacun */
    #[Route('/tips', methods: ['GET'])]
    public function list(Request $request): JsonResponse
    {
        $month = self::month(Payload::fromArray($request->query->all())->string('month'));
        $pools = $this->pools($month);
        $totals = [];
        foreach ($pools as $pool) {
            foreach ($pool->getShares() as $share) {
                $t = &$totals[$share['employeeId']];
                $t ??= ['employeeId' => $share['employeeId'], 'name' => $share['name'], 'amount' => 0, 'days' => 0];
                $t['amount'] += $share['amount'];
                ++$t['days'];
                unset($t);
            }
        }
        $totals = array_values($totals);
        usort($totals, static fn ($a, $b) => [$b['amount'], $a['name']] <=> [$a['amount'], $b['name']]);

        return $this->json([
            'month' => $month,
            'pools' => array_map(self::view(...), $pools),
            'people' => $totals,
            'total' => array_sum(array_map(static fn (TipPool $p) => $p->getAmount(), $pools)),
        ]);
    }

    /** Aperçu du partage avant d'enregistrer : ?date&amount (DT)&method[&employeeIds=1,2] */
    #[Route('/tips/preview', methods: ['GET'])]
    public function preview(Request $request): JsonResponse
    {
        $in = Payload::fromArray($request->query->all());
        [$date, $amount, $method, $ids] = $this->input($in);

        return $this->json(['date' => $date->format('Y-m-d'), 'amount' => $amount, 'method' => $method, 'shares' => $this->split($date, $amount, $method, $ids, false),
            'present' => array_map(static fn (array $p) => ['employeeId' => $p['employee']->getId(), 'name' => $p['employee']->getName(), 'minutes' => $p['minutes']], $this->present($date))]);
    }

    /** { date, amount (DT), method: hours | equal, note?, employeeIds? } */
    #[Route('/tips', methods: ['POST'])]
    public function create(Request $request): JsonResponse
    {
        $in = Payload::fromRequest($request);
        [$date, $amount, $method, $ids] = $this->input($in);
        $user = $this->getUser();
        $pool = new TipPool($this->cafe(), $date, $amount, $method, $in->string('note', null, 120) ?: null, $this->split($date, $amount, $method, $ids, true),
            $user instanceof User ? $user->getDisplayName() : null);
        $this->em->persist($pool);
        $this->em->flush();

        return $this->json(self::view($pool), 201);
    }

    #[Route('/tips/{id}', methods: ['DELETE'], requirements: ['id' => '\d+'])]
    public function delete(int $id): JsonResponse
    {
        $this->em->remove($this->own(TipPool::class, $id));
        $this->em->flush();

        return $this->json(null, 204);
    }

    /** Mes pourboires : ?month=AAAA-MM */
    #[Route('/my-tips', methods: ['GET'])]
    public function mine(Request $request): JsonResponse
    {
        $month = self::month(Payload::fromArray($request->query->all())->string('month'));
        $user = $this->getUser();
        $employee = $user instanceof User ? $user->getEmployee() : null;
        $lines = [];
        if (null !== $employee) {
            foreach ($this->pools($month) as $pool) {
                foreach ($pool->getShares() as $share) {
                    if ($share['employeeId'] === $employee->getId()) {
                        $lines[] = ['date' => $pool->getDate()->format('Y-m-d'), 'amount' => $share['amount'], 'minutes' => $share['minutes'], 'pool' => $pool->getAmount(),
                            'people' => \count($pool->getShares()), 'method' => $pool->getMethod(), 'note' => $pool->getNote()];
                    }
                }
            }
        }

        return $this->json(['month' => $month, 'linked' => null !== $employee, 'lines' => $lines, 'total' => array_sum(array_column($lines, 'amount'))]);
    }

    /** @return array{0: \DateTimeImmutable, 1: int, 2: string, 3: ?list<int>} */
    private function input(Payload $in): array
    {
        $date = $in->date('date') ?? throw new BusinessRuleException(['Indiquez le jour des pourboires.']);
        if ($date > new \DateTimeImmutable('today')) {
            throw new BusinessRuleException(['Les pourboires se partagent le jour même ou après.']);
        }
        $amount = (int) round(($in->float('amount') ?? 0) * 1000);
        if ($amount <= 0 || $amount > 100_000_000) {
            throw new BusinessRuleException(['Indiquez le montant des pourboires.']);
        }
        $method = (string) $in->string('method', TipPool::BY_HOURS);
        if (!\in_array($method, [TipPool::BY_HOURS, TipPool::EQUAL], true)) {
            throw new BusinessRuleException(['Partage attendu : selon les heures (hours) ou à parts égales (equal).']);
        }
        $ids = null;
        if ($in->has('employeeIds')) {
            // Liste JSON, ou « 1,2,3 » dans l'adresse de l'aperçu
            try {
                $ids = $in->ints('employeeIds');
            } catch (\Throwable) {
                $ids = array_map('intval', array_filter(explode(',', (string) $in->string('employeeIds', '', 2000))));
            }
            $ids = array_values(array_unique($ids));
        }

        return [$date, $amount, $method, $ids];
    }

    /** @return list<array{employee: Employee, minutes: int}> personnes au planning ce jour-là (sans les absents) */
    private function present(\DateTimeImmutable $date): array
    {
        $people = [];
        foreach ($this->em->getRepository(Shift::class)->findBy(['cafe' => $this->cafe(), 'date' => $date]) as $shift) {
            if ('absent' === $shift->getAttendance()) {
                continue;
            }
            $id = $shift->getEmployee()->getId();
            $people[$id] ??= ['employee' => $shift->getEmployee(), 'minutes' => 0];
            $people[$id]['minutes'] += $shift->workedMinutes();
        }

        return array_values($people);
    }

    /**
     * Partage du pot. Sans liste : les personnes au planning ce jour-là. Avec une liste : ces personnes
     * (leurs heures du jour si elles en ont ; sans heures, le partage se fait à parts égales).
     *
     * @param ?list<int> $ids
     *
     * @return list<array{employeeId: int, name: string, minutes: int, amount: int}>
     */
    private function split(\DateTimeImmutable $date, int $amount, string $method, ?array $ids, bool $strict): array
    {
        $present = [];
        foreach ($this->present($date) as $p) {
            $present[$p['employee']->getId()] = $p;
        }
        if (null !== $ids) {
            $people = [];
            foreach ($ids as $id) {
                $employee = $this->own(Employee::class, $id);
                $people[] = $present[$id] ?? ['employee' => $employee, 'minutes' => 0];
            }
        } else {
            $people = array_values($present);
        }
        if ([] === $people) {
            if ($strict) {
                throw new BusinessRuleException(['Personne n\'est au planning ce jour-là : choisissez les personnes qui se partagent les pourboires.']);
            }

            return [];
        }
        $totalMinutes = array_sum(array_column($people, 'minutes'));
        $byHours = TipPool::BY_HOURS === $method && $totalMinutes > 0;
        $shares = [];
        foreach ($people as $p) {
            $raw = $byHours ? $amount * $p['minutes'] / $totalMinutes : $amount / \count($people);
            $shares[] = ['employeeId' => $p['employee']->getId(), 'name' => $p['employee']->getName(), 'minutes' => $p['minutes'], 'amount' => (int) (floor($raw / self::STEP) * self::STEP)];
        }
        // Ce qui reste après l'arrondi va à la plus grosse part
        usort($shares, static fn ($a, $b) => [$b['amount'], $b['minutes'], $a['name']] <=> [$a['amount'], $a['minutes'], $b['name']]);
        $shares[0]['amount'] += $amount - array_sum(array_column($shares, 'amount'));

        return $shares;
    }

    /** @return list<TipPool> */
    private function pools(string $month): array
    {
        $start = new \DateTimeImmutable($month.'-01');

        return $this->em->createQuery('SELECT p FROM App\Entity\TipPool p WHERE p.cafe = :cafe AND p.date >= :from AND p.date < :to ORDER BY p.date DESC, p.id DESC')
            ->setParameters(['cafe' => $this->cafe(), 'from' => $start, 'to' => $start->modify('+1 month')])->getResult();
    }

    private static function view(TipPool $p): array
    {
        return ['id' => $p->getId(), 'date' => $p->getDate()->format('Y-m-d'), 'amount' => $p->getAmount(), 'method' => $p->getMethod(), 'note' => $p->getNote(),
            'shares' => $p->getShares(), 'createdBy' => $p->getCreatedBy()];
    }

    private static function month(?string $month): string
    {
        return null !== $month && preg_match('/^\d{4}-(0[1-9]|1[0-2])$/', $month) ? $month : (new \DateTimeImmutable('today'))->format('Y-m');
    }
}
