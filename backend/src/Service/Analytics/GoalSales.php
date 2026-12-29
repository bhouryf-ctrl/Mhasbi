<?php

namespace App\Service\Analytics;

use App\Entity\Article;
use App\Entity\Cafe;
use App\Entity\RegisterTicket;
use App\Entity\SaleLine;
use App\Entity\TableOrder;
use App\Entity\TeamGoal;
use App\Entity\User;
use App\Enum\DocumentStatus;
use App\Enum\OrderStatus;
use Doctrine\ORM\EntityManagerInterface;

/** Ce qui est vendu face aux objectifs de l'équipe : page des objectifs, caisse et prise de commande. */
final class GoalSales
{
    public function __construct(private readonly EntityManagerInterface $em)
    {
    }

    /** @return array<string, array{place: int, target: int, sold: int}> articles de l'objectif du jour validé, par nom ; vide sans objectif */
    public function today(Cafe $cafe): array
    {
        $day = $cafe->businessDay();
        $goal = $this->em->getRepository(TeamGoal::class)->findOneBy(['cafe' => $cafe, 'period' => 'day', 'startsOn' => $day]);
        if (null === $goal || [] === $goal->getItems()) {
            return [];
        }
        [$sold] = $this->sold($cafe, $goal->getStartsOn(), $goal->getEndsOn());
        [$live] = $this->live($cafe, $goal->getStartsOn(), $goal->getEndsOn());
        $out = [];
        foreach ($goal->getItems() as $i => $item) {
            $n = $item['name'];
            $out[$n] = ['place' => $i + 1, 'target' => $item['target'], 'sold' => ($sold[$n] ?? 0) + ($live[$n] ?? 0)];
        }

        return $out;
    }

    /** @return array{0: array<string, int>, 1: int} quantités vendues par article (hors vente au poids) et ventes TTC */
    public function sold(Cafe $cafe, \DateTimeImmutable $from, \DateTimeImmutable $to): array
    {
        $rows = $this->em->createQueryBuilder()
            ->select('COALESCE(a.name, l.label) AS name', 'SUM(l.quantity) AS qty', 'SUM(COALESCE(l.amount, 0)) AS amount', 'MAX(CASE WHEN a.soldByWeight = true THEN 1 ELSE 0 END) AS weighed')
            ->from(SaleLine::class, 'l')->join('l.closure', 'c')->leftJoin('l.article', 'a')
            ->where('c.cafe = :cafe AND c.status != :reading AND c.businessDate BETWEEN :from AND :to')
            ->setParameter('cafe', $cafe)->setParameter('reading', DocumentStatus::Reading)
            ->setParameter('from', $from)->setParameter('to', $to)
            ->groupBy('name')->getQuery()->getArrayResult();
        $sold = [];
        $revenue = 0;
        $amounts = [];
        foreach ($rows as $r) {
            $revenue += (int) $r['amount'];
            if (!(int) $r['weighed']) {
                $sold[(string) $r['name']] = (int) $r['qty'];
                $amounts[(string) $r['name']] = (int) $r['amount'];
            }
        }

        return [$sold, $revenue, $amounts];
    }

    /**
     * Ventes pas encore comptées dans une fin de service (tickets de caisse, commandes à table), pour suivre
     * l'objectif pendant le service ; et ce que chaque serveur a vendu (tickets et commandes, clos ou non).
     *
     * @return array{0: array<string, int>, 1: int, 2: array<int, array<string, int>>}
     */
    public function live(Cafe $cafe, \DateTimeImmutable $from, \DateTimeImmutable $to): array
    {
        $open = [];
        $revenue = 0;
        $byPerson = [];
        $names = [];
        $name = function (?int $articleId, string $label) use (&$names): string {
            if (null === $articleId) {
                return $label;
            }

            return $names[$articleId] ??= $this->em->find(Article::class, $articleId)?->getName() ?? $label;
        };
        $add = static function (?User $who, bool $closed, string $n, int $qty, int $amount) use (&$open, &$revenue, &$byPerson): void {
            if (!$closed) {
                $open[$n] = ($open[$n] ?? 0) + $qty;
                $revenue += $amount;
            }
            $emp = $who?->getEmployee()?->getId();
            if (null !== $emp) {
                $byPerson[$emp][$n] = ($byPerson[$emp][$n] ?? 0) + $qty;
            }
        };
        $tickets = $this->em->createQueryBuilder()->select('t')->from(RegisterTicket::class, 't')
            ->where('t.cafe = :cafe AND t.status = :paid AND t.businessDate BETWEEN :from AND :to')
            ->setParameter('cafe', $cafe)->setParameter('paid', RegisterTicket::PAID)
            ->setParameter('from', $from)->setParameter('to', $to)->getQuery()->getResult();
        foreach ($tickets as $t) {
            foreach ($t->getLines() as $l) {
                $add($t->getSeller(), null !== $t->getClosure(), $name($l['articleId'] ?? null, (string) $l['label']), (int) $l['quantity'], (int) $l['quantity'] * (int) $l['unitPrice']);
            }
        }
        $orders = $this->em->createQueryBuilder()->select('o')->from(TableOrder::class, 'o')
            ->where('o.cafe = :cafe AND o.status IN (:ok) AND o.createdAt BETWEEN :from AND :to')
            ->setParameter('cafe', $cafe)->setParameter('ok', [OrderStatus::Validated, OrderStatus::Served])
            ->setParameter('from', $from->modify('-1 day'))->setParameter('to', $to->modify('+2 days'))->getQuery()->getResult();
        $f = $from->format('Y-m-d');
        $t2 = $to->format('Y-m-d');
        foreach ($orders as $o) {
            $day = $cafe->businessDay($o->getCreatedAt())->format('Y-m-d');
            if ($day < $f || $day > $t2) {
                continue;
            }
            foreach ($o->getLines() as $l) {
                $add($o->getTakenBy() ?? $o->getValidatedBy(), null !== $o->getClosure(), $l->getArticle()?->getName() ?? $l->getLabel(), $l->getQuantity(), $l->getQuantity() * $l->getUnitPrice());
            }
        }

        return [$open, $revenue, $byPerson];
    }
}
