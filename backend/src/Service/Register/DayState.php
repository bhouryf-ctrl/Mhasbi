<?php

namespace App\Service\Register;

use App\Entity\Cafe;
use App\Entity\CashClosure;
use App\Entity\DayClosing;
use App\Entity\Expense;
use App\Entity\PlanningRules;
use App\Entity\Product;
use App\Entity\StockCount;
use App\Entity\StockMovement;
use App\Entity\User;
use App\Enum\MovementType;
use App\Exception\BusinessRuleException;
use App\Service\Analytics\SalesHistoryImport;
use App\Service\Orders\ExpressOrders;
use Doctrine\ORM\EntityManagerInterface;

/** État de la journée : ce que chaque service a enregistré, le calcul du tiroir, et la clôture de la journée. */
final class DayState
{
    public function __construct(private readonly EntityManagerInterface $em, private readonly ServiceDrawer $drawer)
    {
    }

    public function closing(Cafe $cafe, \DateTimeImmutable $day): ?DayClosing
    {
        return $this->em->getRepository(DayClosing::class)->findOneBy(['cafe' => $cafe, 'day' => $day]);
    }

    /** Une journée clôturée ne se corrige qu'après l'avoir rouverte. */
    public function assertOpen(Cafe $cafe, ?\DateTimeImmutable $day): void
    {
        if (null !== $day && null !== $this->closing($cafe, $day)) {
            throw new BusinessRuleException(['La journée est clôturée. Le gérant ou le propriétaire peut la rouvrir pour corriger.']);
        }
    }

    /** @return array<string, mixed> */
    public static function view(?DayClosing $c): array
    {
        return ['closed' => null !== $c, 'at' => $c?->getClosedAt()->format(\DATE_ATOM), 'by' => $c?->getClosedBy()?->getDisplayName(), 'taken' => $c?->getTaken(), 'kept' => $c?->getKept()];
    }

    /** @return list<CashClosure> ventes de la journée, sans l'historique importé ni les tickets qui vérifient un comptage */
    public function closures(Cafe $cafe, \DateTimeImmutable $day): array
    {
        return array_values(array_filter(
            $this->em->getRepository(CashClosure::class)->findBy(['cafe' => $cafe, 'businessDate' => $day], ['id' => 'ASC']),
            static fn (CashClosure $c) => SalesHistoryImport::REGISTER !== $c->getRegister() && !$c->isCheck(),
        ));
    }

    /** Ticket de la caisse qui vérifie le comptage de la journée ; le dernier envoyé s'il y en a plusieurs. */
    public function ticketCheck(Cafe $cafe, \DateTimeImmutable $day): ?CashClosure
    {
        $checks = array_filter($this->em->getRepository(CashClosure::class)->findBy(['cafe' => $cafe, 'businessDate' => $day], ['id' => 'ASC']), static fn (CashClosure $c) => $c->isCheck());
        // Un ticket pas encore vérifié passe devant
        $waiting = array_filter($checks, static fn (CashClosure $c) => !$c->isValidated());

        return array_values([] === $waiting ? array_slice($checks, -1) : $waiting)[0] ?? null;
    }

    /**
     * Services du planning ce jour-là, puis toute autre vente enregistrée. Les montants seulement pour l'équipe de gestion.
     *
     * @param list<CashClosure> $closures
     *
     * @return list<array<string, mixed>>
     */
    public function services(Cafe $cafe, \DateTimeImmutable $day, array $closures, bool $figures): array
    {
        $by = [];
        foreach ($closures as $c) {
            $by[self::key($c->getRegister())] = $c;
        }
        $out = [];
        $rules = $this->em->getRepository(PlanningRules::class)->findOneBy(['cafe' => $cafe]) ?? new PlanningRules($cafe);
        foreach ($rules->shiftsOn($day) as $s) {
            $key = self::key((string) $s['label']);
            $out[$key] = ['label' => (string) $s['label'], 'start' => $s['start'], 'end' => $s['end'], 'planned' => true] + self::service($by[$key] ?? null, $figures);
            unset($by[$key]);
        }
        foreach ($by as $key => $c) {
            $out[$key] = ['label' => $c->getRegister(), 'start' => null, 'end' => null, 'planned' => false] + self::service($c, $figures);
        }

        return array_values($out);
    }

    /** @return array<string, mixed> */
    private static function service(?CashClosure $c, bool $figures): array
    {
        $kind = match (true) {
            null === $c => null,
            RegisterSales::REGISTER === $c->getRegister() => 'till',
            ExpressOrders::REGISTER === $c->getRegister() => 'tables',
            $c->isTicket() => 'ticket',
            default => 'count',
        };

        return [
            'done' => null !== $c, 'kind' => $kind, 'closureId' => $c?->getId(), 'status' => $c?->getStatus()->value,
            'by' => $c?->getRecordedBy()?->getDisplayName(), 'at' => $c?->getCreatedAt()->format(\DATE_ATOM),
            'items' => null === $c || $c->isTotalOnly() ? null : array_sum($c->getLines()->map(static fn ($l) => $l->getQuantity())->toArray()),
            'total' => $figures ? $c?->getNetCollected() : null,
            'lines' => null === $c || !$figures ? [] : array_values($c->getLines()->map(static fn ($l) => [
                'label' => $l->getArticle()?->getName() ?? $l->getLabel(), 'quantity' => $l->getQuantity(), 'amount' => $l->getAmount(),
            ])->toArray()),
        ];
    }

    /**
     * Le calcul de chaque tiroir : monnaie de départ + ventes − ce qui n'est pas en espèces − dépenses = attendu.
     *
     * @param list<CashClosure> $closures
     *
     * @return list<array<string, mixed>>
     */
    public function drawers(Cafe $cafe, \DateTimeImmutable $day, array $closures): array
    {
        $out = [];
        $float = $this->startingFloat($cafe, $day);
        foreach (ServiceDrawer::drawers($closures) as $c) {
            $members = [$c, ...array_filter($closures, static fn (CashClosure $o) => $o !== $c && (
                $o->getCountedWith() === $c
                || (null === $c->getCountedCash() && ServiceDrawer::isService($c) && ServiceDrawer::isService($o) && null === $o->getCountedCash() && null === $o->getCountedWith())
                || (RegisterSales::REGISTER === $c->getRegister() && ExpressOrders::REGISTER === $o->getRegister() && 'room' === $cafe->getSalesMode())
            ))];
            usort($members, static fn (CashClosure $a, CashClosure $b) => $a->getId() <=> $b->getId());
            $sum = static fn (callable $f): int => (int) array_sum(array_map($f, $members));
            // Espèces attendues des ventes, chaque vente comptée une fois
            $cash = $sum(static fn (CashClosure $m) => ($m->getExpectedCash() ?? 0) - $m->getSharedCash());
            $sales = $sum(static fn (CashClosure $m) => $m->getTotalCollected() ?? 0);
            $minus = ['card' => $sum(static fn (CashClosure $m) => $m->getCardAmount() ?? 0), 'credit' => $sum(static fn (CashClosure $m) => $m->getCreditAmount()),
                'open' => $sum(static fn (CashClosure $m) => $m->getOpenAmount()), 'partners' => $sum(static fn (CashClosure $m) => $m->getPartnerDeduction())];
            $repaid = $sum(static fn (CashClosure $m) => $m->getCreditRepaid());
            $start = null === $c->getCountedCash() ? ($c->getOpeningFloat() ?? $float) : ($c->getOpeningFloat() ?? 0);
            $counted = array_map(static fn (Expense $e) => ['id' => $e->getId(), 'label' => $e->getLabel(), 'amount' => $e->getAmountPaid(), 'removable' => false],
                $this->em->getRepository(Expense::class)->findBy(['cafe' => $cafe, 'paidOn' => $day, 'origin' => Expense::FROM_COUNT], ['id' => 'ASC']));
            $before = $this->drawer->countedBefore($c);
            $out[] = [
                'closureId' => $c->getId(), 'label' => $c->getRegister(), 'shared' => ServiceDrawer::isService($c) || RegisterSales::REGISTER === $c->getRegister(),
                'float' => $start,
                // Tiroir déjà compté plus tôt ce jour-là : la monnaie de départ reste à dire, l'attendu n'est pas encore sûr
                'before' => null === $before ? null : ['label' => $before->getRegister(), 'counted' => $before->getCountedCash()],
                'sales' => array_map(static fn (CashClosure $m) => ['label' => $m->getRegister(), 'amount' => $m->getTotalCollected() ?? 0], $members),
                ...$minus, 'repaid' => $repaid,
                // Ticket dont les espèces et la carte ne font pas le total
                'other' => $cash - ($sales - array_sum($minus) + $repaid),
                'expenses' => [...self::match(DayOuts::of($this->em, $c), $c->getDayOuts()), ...self::match($counted, $c->getDrawerOuts())],
                'expected' => $start + $cash - $c->getDrawerOuts() - $c->getDayOuts(),
                'counted' => $c->getCountedCash(), 'countedBy' => $c->getCountedBy()?->getDisplayName(), 'gap' => $c->getCashGap(), 'reason' => $c->getGapReason(),
            ];
        }

        return $out;
    }

    /**
     * Le détail des dépenses quand il fait bien le montant du tiroir ; sinon une seule ligne.
     *
     * @param list<array<string, mixed>> $list
     *
     * @return list<array<string, mixed>>
     */
    private static function match(array $list, int $amount): array
    {
        if ($amount === array_sum(array_column($list, 'amount'))) {
            return $list;
        }

        return 0 === $amount ? [] : [['id' => null, 'label' => 'Dépenses payées en espèces', 'amount' => $amount, 'removable' => false]];
    }

    /** Monnaie de départ : ce qui a été laissé à la dernière clôture, sinon celle des réglages. */
    public function startingFloat(Cafe $cafe, \DateTimeImmutable $day): int
    {
        $last = $this->em->createQuery('SELECT d FROM '.DayClosing::class.' d WHERE d.cafe = :cafe AND d.day < :day ORDER BY d.day DESC')
            ->setParameter('cafe', $cafe)->setParameter('day', $day, 'date_immutable')->setMaxResults(1)->getOneOrNullResult();

        return $last?->getKept() ?? $cafe->getCashFloat();
    }

    /**
     * Restants et casse déjà notés, par service.
     *
     * @return list<array{service: string, counted: bool, at: ?string, by: ?string, rows: list<array<string, mixed>>}>
     */
    public function handovers(Cafe $cafe, \DateTimeImmutable $day, bool $gaps = false): array
    {
        $out = [];
        $row = static function (string $service, Product $p) use (&$out): string {
            $key = self::key($service);
            $out[$key] ??= ['service' => $service, 'counted' => false, 'at' => null, 'by' => null, 'rows' => []];
            $out[$key]['rows'][$p->getId()] ??= ['productId' => $p->getId(), 'product' => $p->getName(), 'unit' => $p->getUnit()->value, 'remaining' => null, 'broken' => 0];

            return $key;
        };
        foreach ($this->em->getRepository(StockCount::class)->findBy(['cafe' => $cafe, 'countedOn' => $day], ['id' => 'ASC']) as $c) {
            if (null === $c->getService()) {
                continue;
            }
            $key = $row($c->getService(), $c->getProduct());
            $out[$key]['rows'][$c->getProduct()->getId()]['remaining'] = $c->getCounted();
            if ($gaps) {
                // Réservé au gérant : l'employé compte sans connaître l'attendu
                $out[$key]['rows'][$c->getProduct()->getId()]['gap'] = $c->getCounted() - $c->getExpected();
            }
            $out[$key] = ['counted' => true, 'at' => $c->getCreatedAt()->format(\DATE_ATOM), 'by' => $c->getCountedBy()?->getDisplayName()] + $out[$key];
        }
        foreach ($this->em->getRepository(StockMovement::class)->findBy(['cafe' => $cafe, 'occurredOn' => $day, 'type' => MovementType::Loss], ['id' => 'ASC']) as $m) {
            if (!str_starts_with((string) $m->getReason(), 'Casse · ')) {
                continue;
            }
            $key = $row(mb_substr((string) $m->getReason(), 8), $m->getProduct());
            $out[$key]['rows'][$m->getProduct()->getId()]['broken'] -= $m->getQuantity();
        }

        return array_values(array_map(static fn (array $h) => ['rows' => array_values($h['rows'])] + $h, $out));
    }

    public function close(Cafe $cafe, \DateTimeImmutable $day, ?User $by, ?int $taken, ?int $kept): DayClosing
    {
        if (null !== $done = $this->closing($cafe, $day)) {
            return $done;
        }
        if (null !== $taken || null !== $kept) {
            $drawers = array_filter($this->drawers($cafe, $day, $this->closures($cafe, $day)), static fn (array $d) => null !== $d['counted']);
            $inside = array_sum(array_column($drawers, 'counted'));
            if (($taken ?? 0) < 0 || ($kept ?? 0) < 0 || ($taken ?? 0) + ($kept ?? 0) > $inside) {
                throw new BusinessRuleException([sprintf('Le tiroir contient %s.', \App\Service\Money::format($inside))]);
            }
            $taken ??= $inside - (int) $kept;
            $kept ??= $inside - $taken;
        }
        $closing = new DayClosing($cafe, $day, $by, $taken, $kept);
        $this->em->persist($closing);
        $this->em->flush();

        return $closing;
    }

    /** Rouvrir : le tiroir est à recompter. Les tickets de caisse et la clôture Z déjà enregistrée ne changent pas. */
    public function reopen(Cafe $cafe, \DateTimeImmutable $day, ServiceDrawer $drawer, bool $keepCount): void
    {
        $closing = $this->closing($cafe, $day) ?? throw new BusinessRuleException(['La journée n\'est pas clôturée.']);
        $this->em->remove($closing);
        if (!$keepCount) {
            foreach ($this->closures($cafe, $day) as $c) {
                if (null !== $c->getCountedCash()) {
                    $c->setCountedCash(null);
                    $c->setGapReason(null);
                    $drawer->sync($c);
                }
            }
        }
        $this->em->flush();
    }

    private static function key(string $label): string
    {
        return mb_strtolower(trim($label));
    }
}
