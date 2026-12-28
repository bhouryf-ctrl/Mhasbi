<?php

namespace App\Service\Stats;

use App\Entity\Cafe;
use App\Enum\DocumentStatus;
use App\Enum\MovementType;
use Doctrine\DBAL\Connection;

/**
 * Indicateurs du tableau de bord, calculés à partir des clôtures validées.
 * Les périodes sont inclusives ; montants en millimes.
 */
final class DashboardStats
{
    public function __construct(private readonly Connection $db)
    {
    }

    /** @return list<array{date: string, revenue: int}> chiffre d'affaires par jour (toutes caisses cumulées) */
    public function revenueByDay(Cafe $cafe, \DateTimeImmutable $from, \DateTimeImmutable $to): array
    {
        $rows = $this->db->fetchAllAssociative(
            'SELECT business_date AS date, SUM(COALESCE(total_collected, 0) - partner_discount) AS revenue
               FROM cash_closure
              WHERE cafe_id = :cafe AND status = :status AND business_date BETWEEN :from AND :to
              GROUP BY business_date ORDER BY business_date',
            $this->params($cafe, $from, $to),
        );

        return array_map(static fn (array $r) => ['date' => $r['date'], 'revenue' => (int) $r['revenue']], $rows);
    }

    public function revenue(Cafe $cafe, \DateTimeImmutable $from, \DateTimeImmutable $to): int
    {
        return (int) $this->db->fetchOne(
            'SELECT COALESCE(SUM(total_collected - partner_discount), 0) FROM cash_closure
              WHERE cafe_id = :cafe AND status = :status AND business_date BETWEEN :from AND :to',
            $this->params($cafe, $from, $to),
        );
    }

    public function revenueToVerify(Cafe $cafe, \DateTimeImmutable $day): int
    {
        return (int) $this->db->fetchOne(
            'SELECT COALESCE(SUM(total_collected - partner_discount), 0) FROM cash_closure WHERE cafe_id = :cafe AND status = :status AND business_date = :day',
            ['cafe' => $cafe->getId(), 'status' => DocumentStatus::ToVerify->value, 'day' => $day->format('Y-m-d')],
        );
    }

    /** @return list<array{article: string, quantity: int, amount: int}> classement des meilleures ventes */
    public function salesByArticle(Cafe $cafe, \DateTimeImmutable $from, \DateTimeImmutable $to): array
    {
        $rows = $this->db->fetchAllAssociative(
            'SELECT a.name AS article, SUM(l.quantity) AS quantity, SUM(COALESCE(l.amount, 0)) AS amount
               FROM sale_line l
               JOIN cash_closure c ON c.id = l.closure_id
               JOIN article a ON a.id = l.article_id
              WHERE c.cafe_id = :cafe AND c.status = :status AND c.business_date BETWEEN :from AND :to
              GROUP BY a.name ORDER BY quantity DESC, a.name',
            $this->params($cafe, $from, $to),
        );

        return array_map(static fn (array $r) => [
            'article' => $r['article'],
            'quantity' => (int) $r['quantity'],
            'amount' => (int) $r['amount'],
        ], $rows);
    }

    /** @return list<array{product: string, unit: string, quantity: int, cost: int}> consommation par ingrédient */
    public function consumptionByProduct(Cafe $cafe, \DateTimeImmutable $from, \DateTimeImmutable $to): array
    {
        $rows = $this->db->fetchAllAssociative(
            'SELECT p.name AS product, p.unit, -SUM(m.quantity) AS quantity, -SUM(m.value) AS cost
               FROM stock_movement m
               JOIN product p ON p.id = m.product_id
              WHERE m.cafe_id = :cafe AND m.type = :sale AND m.occurred_on BETWEEN :from AND :to
              GROUP BY p.name, p.unit ORDER BY p.name',
            ['cafe' => $cafe->getId(), 'sale' => MovementType::Sale->value, 'from' => $from->format('Y-m-d'), 'to' => $to->format('Y-m-d')],
        );

        return array_map(static fn (array $r) => [
            'product' => $r['product'],
            'unit' => $r['unit'],
            'quantity' => (int) $r['quantity'],
            'cost' => (int) $r['cost'],
        ], $rows);
    }

    /**
     * Tableau de bord d'une période, comparé à la période précédente de même durée.
     *
     * @return array<string, mixed>
     */
    public function summary(Cafe $cafe, \DateTimeImmutable $from, \DateTimeImmutable $to, bool $complete = true): array
    {
        $days = (int) $from->diff($to)->days + 1;
        $revenue = $this->revenue($cafe, $from, $to);
        // Évolution : sur des jours complets uniquement (la période recule d'un jour si le dernier est entamé)
        $compareTo = $complete ? $to : $to->modify('-1 day');
        $compareFrom = $complete ? $from : $from->modify('-1 day');
        $current = $complete ? $revenue : $this->revenue($cafe, $compareFrom, $compareTo);
        $previousTo = $compareFrom->modify('-1 day');
        $previousFrom = $previousTo->modify(sprintf('-%d days', $days - 1));
        $previous = $this->revenue($cafe, $previousFrom, $previousTo);
        // Comparaison valable seulement si les deux périodes ont des ventes validées : sinon pas de pourcentage
        // (évite un « −100 % » à côté des ventes du jour quand aucune journée complète n'est encore clôturée)
        $comparable = $previous > 0 && [] !== array_filter($this->revenueByDay($cafe, $compareFrom, $compareTo), static fn (array $d) => $d['revenue'] > 0);

        return [
            'period' => ['from' => $from->format('Y-m-d'), 'to' => $to->format('Y-m-d')],
            'revenue' => $revenue,
            'previousRevenue' => $previous,
            'revenueChange' => $comparable ? round(($current - $previous) / $previous * 100, 1) : null,
            'dayComplete' => $complete,
            // Clôtures et comptages encore à vérifier ce jour-là : hors chiffre d'affaires tant que le gérant n'a pas validé
            'revenueToVerifyToday' => $this->revenueToVerify($cafe, $to),
            'revenueByDay' => $this->everyDay($this->revenueByDay($cafe, $from, $to), $from, $to),
            'salesByArticle' => $this->salesByArticle($cafe, $from, $to),
            'consumption' => $this->consumptionByProduct($cafe, $from, $to),
        ];
    }

    /**
     * La journée est-elle complète ? Elle l'est une fois clôturée, ou avec autant de ventes validées que de services
     * prévus (matin et soir : deux). La caisse et les commandes à table se remplissent toute la journée : elles n'en font
     * jamais une. Évite la « fausse baisse » quand seul le matin est clôturé.
     */
    public function hasSales(Cafe $cafe, \DateTimeImmutable $day): bool
    {
        if (false !== $this->db->fetchOne('SELECT 1 FROM day_closing WHERE cafe_id = :cafe AND day = :day', ['cafe' => $cafe->getId(), 'day' => $day->format('Y-m-d')])) {
            return true;
        }
        $services = $this->db->fetchOne('SELECT shifts FROM planning_rules WHERE cafe_id = :cafe', ['cafe' => $cafe->getId()]);
        $expected = false === $services ? 1 : max(1, \count(json_decode((string) $services, true) ?: []));
        $validated = (int) $this->db->fetchOne(
            'SELECT COUNT(*) FROM cash_closure WHERE cafe_id = :cafe AND status = :status AND business_date = :day AND register NOT IN (:tables, :till) AND ticket_check IS NULL',
            ['cafe' => $cafe->getId(), 'status' => DocumentStatus::Validated->value, 'day' => $day->format('Y-m-d'), 'tables' => \App\Service\Orders\ExpressOrders::REGISTER, 'till' => \App\Service\Register\RegisterSales::REGISTER],
        );

        return $validated >= $expected;
    }

    /**
     * Chaque jour de la période, à 0 s'il n'a pas de vente (un graphique de 7 jours garde 7 barres).
     *
     * @param list<array{date: string, revenue: int}> $rows
     *
     * @return list<array{date: string, revenue: int}>
     */
    private function everyDay(array $rows, \DateTimeImmutable $from, \DateTimeImmutable $to): array
    {
        if ($from->diff($to)->days > 31) {
            return $rows;
        }
        $byDate = array_column($rows, 'revenue', 'date');
        $days = [];
        for ($d = $from; $d <= $to; $d = $d->modify('+1 day')) {
            $days[] = ['date' => $d->format('Y-m-d'), 'revenue' => (int) ($byDate[$d->format('Y-m-d')] ?? 0)];
        }

        return $days;
    }

    /** @return array<string, mixed> */
    private function params(Cafe $cafe, \DateTimeImmutable $from, \DateTimeImmutable $to): array
    {
        return [
            'cafe' => $cafe->getId(),
            'status' => DocumentStatus::Validated->value,
            'from' => $from->format('Y-m-d'),
            'to' => $to->format('Y-m-d'),
        ];
    }
}
