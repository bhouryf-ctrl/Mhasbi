<?php

namespace App\Service\Analytics;

use App\Entity\Cafe;
use App\Entity\DiningTable;
use App\Entity\OrderLine;
use App\Entity\SaleLine;
use App\Entity\TableOrder;
use App\Enum\DocumentStatus;
use App\Service\Orders\ExpressOrders;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Chiffre d'affaires par serveur : chaque commande de table compte pour le serveur affecté à la table
 * au service où la vente a été validée, quelle que soit la personne qui l'a saisie.
 *
 * Les tables sans serveur et les ventes hors tables (caisse, comptage) sont à part, jamais attribuées à quelqu'un.
 * Mêmes montants que les autres analyses : prix de la carte, avant remise partenaire.
 */
final class ServerSales
{
    public function __construct(private readonly EntityManagerInterface $em, private readonly \App\Service\Room\TableServers $tableServers)
    {
    }

    /** @return array<string, mixed> */
    public function build(Cafe $cafe, string $period, \DateTimeImmutable $date, \DateTimeImmutable $today): array
    {
        [$from, $end] = SalesReport::bounds($period, $date);
        // Période en cours : comparée au même nombre de jours de la précédente
        $to = $from <= $today && $end > $today ? $today : $end;
        $before = 'month' === $period ? $from->modify('-1 month') : $from->modify('-7 days');
        $lastDayBefore = $from->modify('-1 day');
        $beforeEnd = 'month' === $period && $to == $end ? $lastDayBefore : min($lastDayBefore, $before->modify('+'.(int) $from->diff($to)->days.' days'));

        $now = $this->byServer($cafe, $from, $to);
        $previous = $this->byServer($cafe, $before, $beforeEnd);
        $assigned = [];
        foreach ($this->em->getRepository(DiningTable::class)->findBy(['cafe' => $cafe, 'active' => true], ['number' => 'ASC']) as $table) {
            foreach ($this->tableServers->ofDay($table) as $server) {
                $key = self::key($server->getId(), $server->getName());
                $assigned[$key][] = $table->getDisplayName();
                // Des tables, mais rien vendu sur la période : il apparaît quand même
                $now[$key] ??= ['name' => $server->getName(), 'revenue' => 0, 'orders' => 0, 'days' => 0];
            }
        }

        $free = $now[''] ?? ['revenue' => 0, 'orders' => 0];
        unset($now['']);
        $served = array_sum(array_column($now, 'revenue'));
        $servers = [];
        foreach ($now as $key => $s) {
            $servers[] = [
                'name' => $s['name'],
                'revenue' => $s['revenue'],
                'share' => $served > 0 ? round($s['revenue'] / $served * 100, 1) : 0.0,
                'orders' => $s['orders'],
                'average' => $s['orders'] > 0 ? (int) round($s['revenue'] / $s['orders']) : null,
                'days' => $s['days'],
                'previous' => $previous[$key]['revenue'] ?? 0,
                'tables' => $assigned[$key] ?? [],
            ];
        }
        usort($servers, static fn (array $a, array $b) => $b['revenue'] <=> $a['revenue'] ?: strcmp($a['name'], $b['name']));

        return [
            'period' => $period,
            'from' => $from->format('Y-m-d'),
            'to' => $end->format('Y-m-d'),
            'current' => $from <= $today && $end >= $today,
            'servers' => $servers,
            'served' => $served,
            'unassigned' => ['revenue' => $free['revenue'], 'orders' => $free['orders']],
            'away' => $this->away($cafe, $from, $to),
            'guests' => $this->guests($cafe, $from, $to),
            'withoutTable' => $this->withoutTable($cafe, $from, $to),
            'assignedTables' => \count(array_unique(array_merge([], ...array_values($assigned)))),
        ];
    }

    private static function key(int|string|null $id, ?string $name): string
    {
        // Fiche supprimée : il reste le nom noté sur la vente
        return null !== $id ? 'e'.$id : (null === $name ? '' : 'n'.$name);
    }

    /** @return array<string, array{name: string, revenue: int, orders: int, days: int}> clé vide : tables sans serveur */
    private function byServer(Cafe $cafe, \DateTimeImmutable $from, \DateTimeImmutable $to): array
    {
        $rows = $this->em->createQueryBuilder()
            ->select('e.id AS id', 'CASE WHEN e.id IS NULL THEN o.serverName ELSE e.name END AS name',
                'SUM(l.unitPrice * l.quantity) AS revenue', 'COUNT(DISTINCT NULLIF(CASE WHEN o.splitOff = true THEN 0 ELSE o.id END, 0)) AS orders', 'COUNT(DISTINCT c.businessDate) AS days')
            ->from(OrderLine::class, 'l')->join('l.order', 'o')->join('o.closure', 'c')->leftJoin('o.server', 'e')
            // La vente du jour est retirée d'une commande annulée : seules les vraies ventes ont une clôture
            ->where('o.cafe = :cafe AND o.away IS NULL AND c.businessDate BETWEEN :from AND :to')
            ->setParameter('cafe', $cafe)->setParameter('from', $from)->setParameter('to', $to)
            ->groupBy('e.id', 'e.name', 'name')
            ->getQuery()->getArrayResult();
        $out = [];
        foreach ($rows as $r) {
            $out[self::key($r['id'], $r['name'])] = ['name' => (string) $r['name'], 'revenue' => (int) $r['revenue'], 'orders' => (int) $r['orders'], 'days' => (int) $r['days']];
        }

        return $out;
    }

    /**
     * Ventes à emporter et livraisons, frais compris : elles ne comptent pour aucune table.
     *
     * @return array{takeaway: array{revenue: int, orders: int}, delivery: array{revenue: int, orders: int}}
     */
    private function away(Cafe $cafe, \DateTimeImmutable $from, \DateTimeImmutable $to): array
    {
        $rows = $this->em->createQueryBuilder()
            ->select('o.away AS kind', 'SUM(l.unitPrice * l.quantity) AS revenue', 'COUNT(DISTINCT o.id) AS orders')
            ->from(OrderLine::class, 'l')->join('l.order', 'o')->join('o.closure', 'c')
            ->where('o.cafe = :cafe AND o.away IS NOT NULL AND c.businessDate BETWEEN :from AND :to')
            ->setParameter('cafe', $cafe)->setParameter('from', $from)->setParameter('to', $to)
            ->groupBy('o.away')->getQuery()->getArrayResult();
        $out = array_fill_keys([TableOrder::TAKEAWAY, TableOrder::DELIVERY], ['revenue' => 0, 'orders' => 0]);
        foreach ($rows as $r) {
            $out[$r['kind']] = ['revenue' => (int) $r['revenue'], 'orders' => (int) $r['orders']];
        }

        return $out;
    }

    /**
     * Clients comptés aux tables et leur dépense. Une tablée sans nombre de clients n'entre pas dans la moyenne.
     *
     * @return array{count: int, average: ?int, uncounted: int} uncounted : tablées sans nombre de clients
     */
    private function guests(Cafe $cafe, \DateTimeImmutable $from, \DateTimeImmutable $to): array
    {
        $rows = $this->em->getConnection()->fetchAllAssociative('SELECT o.sitting, SUM(o.guests) AS guests, SUM((SELECT SUM(l.unit_price * l.quantity) FROM order_line l WHERE l.order_id = o.id)) AS revenue
            FROM table_order o JOIN cash_closure c ON c.id = o.closure_id
            WHERE o.cafe_id = :cafe AND o.sitting IS NOT NULL AND c.business_date BETWEEN :from AND :to GROUP BY o.sitting', ['cafe' => $cafe->getId(), 'from' => $from->format('Y-m-d'), 'to' => $to->format('Y-m-d')]);
        $counted = array_filter($rows, static fn (array $r) => (int) $r['guests'] > 0);
        $count = (int) array_sum(array_column($counted, 'guests'));

        return ['count' => $count, 'average' => $count > 0 ? (int) round(array_sum(array_column($counted, 'revenue')) / $count) : null, 'uncounted' => \count($rows) - \count($counted)];
    }

    /** Ventes de la période faites ailleurs qu'aux tables : caisse, comptage, tickets importés. */
    private function withoutTable(Cafe $cafe, \DateTimeImmutable $from, \DateTimeImmutable $to): int
    {
        return (int) $this->em->createQueryBuilder()->select('SUM(COALESCE(l.amount, 0))')
            ->from(SaleLine::class, 'l')->join('l.closure', 'c')
            ->where('c.cafe = :cafe AND c.status != :reading AND c.businessDate BETWEEN :from AND :to AND (c.register IS NULL OR c.register != :tables)')
            ->setParameter('cafe', $cafe)->setParameter('reading', DocumentStatus::Reading)->setParameter('tables', ExpressOrders::REGISTER)
            ->setParameter('from', $from)->setParameter('to', $to)
            ->getQuery()->getSingleScalarResult();
    }
}
