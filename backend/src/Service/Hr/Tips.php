<?php

namespace App\Service\Hr;

use App\Entity\Cafe;
use App\Entity\CashClosure;
use App\Entity\Employee;
use App\Entity\Shift;
use App\Entity\TipPool;
use App\Entity\User;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Pourboires notés à la clôture de caisse. Le propriétaire choisit : tout au serveur qui ferme la caisse
 * ou partagé entre l'équipe du jour (selon les heures) ; donnés en espèces tout de suite ou ajoutés à la paie.
 */
final class Tips
{
    /** Parts arrondies à 100 millimes ; le reste va à la plus grosse part */
    private const STEP = 100;

    public function __construct(private readonly EntityManagerInterface $em)
    {
    }

    /** @return list<array{employee: Employee, minutes: int}> personnes au planning ce jour-là (sans les absents) */
    public function present(Cafe $cafe, \DateTimeImmutable $date): array
    {
        $people = [];
        foreach ($this->em->getRepository(Shift::class)->findBy(['cafe' => $cafe, 'date' => $date]) as $shift) {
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
     * @param list<array{employee: Employee, minutes: int}> $people
     *
     * @return list<array{employeeId: int, name: string, minutes: int, amount: int}>
     */
    public static function split(array $people, int $amount, string $method): array
    {
        if ([] === $people) {
            return [];
        }
        $totalMinutes = array_sum(array_column($people, 'minutes'));
        $byHours = TipPool::BY_HOURS === $method && $totalMinutes > 0;
        $shares = [];
        foreach ($people as $p) {
            $raw = $byHours ? $amount * $p['minutes'] / $totalMinutes : $amount / \count($people);
            $shares[] = ['employeeId' => $p['employee']->getId(), 'name' => $p['employee']->getName(), 'minutes' => $p['minutes'], 'amount' => (int) (floor($raw / self::STEP) * self::STEP)];
        }
        usort($shares, static fn ($a, $b) => [$b['amount'], $b['minutes'], $a['name']] <=> [$a['amount'], $a['minutes'], $b['name']]);
        $shares[0]['amount'] += $amount - array_sum(array_column($shares, 'amount'));

        return $shares;
    }

    /**
     * Pourboires de la clôture (remplace ceux déjà notés). 0 : plus de pourboires.
     * Sans serveur connu ni personne au planning, le pot reste noté au nom de personne.
     */
    public function recordForClosure(CashClosure $closure, int $amount, ?User $by): ?TipPool
    {
        foreach ($this->em->getRepository(TipPool::class)->findBy(['closure' => $closure]) as $old) {
            $this->em->remove($old);
        }
        if ($amount <= 0) {
            return null;
        }
        $cafe = $closure->getCafe();
        $date = $closure->getBusinessDate() ?? new \DateTimeImmutable('today');
        $server = $by?->getEmployee();
        $people = Cafe::TIPS_TO_SERVER === $cafe->getTipsTo() && null !== $server
            ? [['employee' => $server, 'minutes' => 0]]
            : $this->present($cafe, $date);
        $pool = new TipPool($cafe, $date, $amount, TipPool::BY_HOURS, 'Clôture de caisse', self::split($people, $amount, TipPool::BY_HOURS), $by?->getDisplayName());
        $pool->setClosure($closure, $cafe->getTipsPayout());
        $this->em->persist($pool);

        return $pool;
    }

    /** Pourboires du mois à ajouter à la paie de la personne (choix « sur la paie ») */
    public function forPayslip(Employee $employee, string $month): int
    {
        $start = new \DateTimeImmutable($month.'-01');
        $pools = $this->em->createQuery('SELECT p FROM App\Entity\TipPool p WHERE p.cafe = :cafe AND p.payout = :payslip AND p.date >= :from AND p.date < :to')
            ->setParameters(['cafe' => $employee->getCafe(), 'payslip' => Cafe::TIPS_PAYSLIP, 'from' => $start, 'to' => $start->modify('+1 month')])->getResult();
        $total = 0;
        foreach ($pools as $pool) {
            foreach ($pool->getShares() as $share) {
                if ($share['employeeId'] === $employee->getId()) {
                    $total += $share['amount'];
                }
            }
        }

        return $total;
    }
}
