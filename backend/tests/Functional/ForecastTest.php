<?php

namespace App\Tests\Functional;

use App\Entity\Article;
use App\Entity\CashClosure;
use App\Entity\Product;
use App\Entity\RegisterTicket;
use App\Entity\SaleLine;
use App\Entity\User;
use App\Enum\DocumentStatus;
use App\Service\Analytics\SalesForecast;
use App\Service\Analytics\TunisianCalendar;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Ventes prévues : coût de l'équipe au planning, achats proposés et hausses de prix des fournisseurs.
 */
final class ForecastTest extends ApiTestCase
{
    private User $owner;

    protected function setUp(): void
    {
        parent::setUp();
        $this->owner = $this->createCafe('Café Prévu');
        $this->loginAs($this->owner);
    }

    /** Vente validée d'un jour passé : $quantity expressos à 1,500 DT, avec les tickets donnés (heure => montant) */
    private function sale(string $date, int $quantity, array $tickets = []): void
    {
        $em = static::getContainer()->get(EntityManagerInterface::class);
        $cafe = $em->find(\App\Entity\Cafe::class, $this->owner->getCafe()->getId());
        $closure = new CashClosure($cafe, 'Caisse');
        $closure->setBusinessDate(new \DateTimeImmutable($date));
        $closure->setAmounts($quantity * 1_500, $quantity * 1_500, 0);
        $line = new SaleLine('Expresso', $quantity, $quantity * 1_500);
        $line->setArticle($em->getRepository(Article::class)->findOneBy(['cafe' => $cafe, 'name' => 'Expresso']));
        $closure->addLine($line);
        $closure->setStatus(DocumentStatus::Validated);
        $em->persist($closure);
        $em->flush();
        foreach ($tickets as $hour => $amount) {
            $n = 1 + (int) $em->getConnection()->fetchOne('SELECT COALESCE(MAX(ticket_number), 0) FROM register_ticket WHERE cafe_id = ?', [$cafe->getId()]);
            $ticket = new RegisterTicket($cafe, $n, null, [['articleId' => null, 'label' => 'Expresso', 'quantity' => 1, 'unitPrice' => $amount]], 'cash', null);
            $em->persist($ticket);
            $em->flush();
            $em->getConnection()->executeStatement('UPDATE register_ticket SET business_date = :d, created_at = :t WHERE id = :id',
                ['d' => $date, 't' => (new \DateTimeImmutable($date))->modify("+$hour hours")->format('Y-m-d H:i:s'), 'id' => $ticket->getId()]);
        }
    }

    /** Un jour futur et ses jours passés comparables */
    private function futureDay(): \DateTimeImmutable
    {
        // Lundi de la semaine suivante : toute la semaine est à venir
        return new \DateTimeImmutable('monday next week');
    }

    public function testComparableDaysStayInThePastAndFollowRamadan(): void
    {
        $today = new \DateTimeImmutable('2026-12-24');
        // Trois semaines plus loin : les quatre derniers mêmes jours déjà passés
        self::assertSame(['2026-12-21', '2026-12-14', '2026-12-07', '2026-11-30'], SalesForecast::comparableDays(new \DateTimeImmutable('2027-01-11'), $today));
        // Le jour même ne se compare pas à lui-même
        self::assertSame('2026-12-17', SalesForecast::comparableDays($today, $today)[0]);
        $ramadan = new \DateTimeImmutable(TunisianCalendar::RAMADAN[2027][0]);
        foreach (SalesForecast::comparableDays($ramadan, $ramadan) as $d) {
            self::assertTrue(TunisianCalendar::isRamadan(new \DateTimeImmutable($d)));
        }
    }

    public function testTeamCostIsComparedToForecastSales(): void
    {
        $monday = $this->futureDay();
        foreach (SalesForecast::comparableDays($monday, new \DateTimeImmutable('today')) as $d) {
            // 300 DT le lundi : coup de feu à 9 h et 10 h, calme l'après-midi
            $this->sale($d, 200, [9 => 140_000, 10 => 140_000, 15 => 5_000, 16 => 5_000, 17 => 10_000]);
        }
        $sami = $this->api('POST', '/api/employees', ['name' => 'Sami', 'weeklyHours' => 48, 'monthlySalary' => 1_000_000, 'salaryBasis' => 'gross'])['id'];
        $amira = $this->api('POST', '/api/employees', ['name' => 'Amira'])['id'];
        $day = $monday->format('Y-m-d');
        $this->api('POST', '/api/shifts', ['employeeId' => $sami, 'date' => $day, 'start' => '09:00', 'end' => '18:00']);
        $this->api('POST', '/api/shifts', ['employeeId' => $amira, 'date' => $day, 'start' => '14:00', 'end' => '18:00']);

        $cost = $this->api('GET', '/api/planning/cost?week='.$day);
        self::assertResponseIsSuccessful();
        self::assertSame(300_000, $cost['days'][0]['sales']);
        self::assertFalse($cost['days'][0]['actual']);
        self::assertSame(13 * 60, $cost['totals']['minutes']);
        self::assertSame((int) round(300_000 / 13), $cost['totals']['salesPerHour']);
        // 1 000 DT brut + cotisations patronales, ramenés à 208 h : 9 h coûtent plus que le brut seul
        self::assertGreaterThan((int) (1_000_000 / 208 * 9), $cost['totals']['cost']);
        self::assertLessThan((int) (1_300_000 / 208 * 9), $cost['totals']['cost']);
        self::assertEqualsWithDelta($cost['totals']['cost'] / 300_000 * 100, $cost['totals']['percent'], 6);
        self::assertSame(['Amira'], $cost['missingSalaries']);
        // 9 h – 11 h : une personne pour 280 DT ; 14 h – 18 h : deux personnes pour presque rien
        self::assertSame([[$day, '09:00', '11:00', 'under'], [$day, '14:00', '18:00', 'over']],
            array_map(static fn ($s) => [$s['date'], $s['from'], $s['to'], $s['kind']], $cost['slots']));

        // Le gérant : ni coût ni pourcentage (il en déduirait les salaires)
        $manager = $this->api('POST', '/api/accounts', ['email' => $email = sprintf('g-%s@example.test', bin2hex(random_bytes(4))), 'role' => 'manager']);
        $this->api('PATCH', '/api/settings', ['managerSeesMoney' => false]);
        $this->logout();
        $this->useToken($this->api('POST', '/api/login', ['email' => $email, 'password' => $manager['temporaryPassword']])['token']);
        $this->api('PATCH', '/api/me', ['currentPassword' => $manager['temporaryPassword'], 'newPassword' => 'un-autre-mot-de-passe']);
        $seen = $this->api('GET', '/api/planning/cost?week='.$day);
        self::assertResponseIsSuccessful();
        self::assertSame([null, null, null, null], [$seen['totals']['cost'], $seen['totals']['percent'], $seen['totals']['sales'], $seen['days'][0]['sales']]);
        self::assertSame([], $seen['missingSalaries']);
        self::assertCount(2, $seen['slots']);
    }

    public function testPurchaseOrderFollowsForecastSales(): void
    {
        $today = $this->owner->getCafe()->businessDay();
        // 100 expressos chaque jour des 4 dernières semaines : 14 g de café chacun
        for ($i = 1; $i <= 28; ++$i) {
            $this->sale($today->modify("-$i days")->format('Y-m-d'), 100);
        }
        $em = static::getContainer()->get(EntityManagerInterface::class);
        $em->getConnection()->executeStatement("UPDATE product SET quantity = 5000, min_threshold = 1000 WHERE name = 'Café en grain' AND cafe_id = ?", [$this->owner->getCafe()->getId()]);

        // Au-dessus du seuil, mais 7 jours et aujourd'hui demandent 8 × 1,4 kg
        $order = $this->api('GET', '/api/purchase-order?days=7');
        $coffee = self::byName($order[0]['lines'], 'Café en grain', 'product');
        self::assertFalse($coffee['belowThreshold']);
        self::assertSame(8 * 1_400, $coffee['need']);
        self::assertSame(8 * 1_400 + 1_000 - 5_000, $coffee['suggested']);
        self::assertSame(3, $coffee['daysLeft']);

        // Deux jours seulement : le stock suffit
        self::assertSame([], array_filter(array_merge([], ...array_column($this->api('GET', '/api/purchase-order?days=1'), 'lines')), static fn ($l) => 'Café en grain' === $l['product']));
    }

    /** Jours à venir tels que l'écran les montre, par date */
    private function comingDays(int $days = 7): array
    {
        $r = $this->api('GET', '/api/analytics/forecast?cover='.$days);
        self::assertResponseIsSuccessful();

        return [array_column($r['days'], null, 'date'), $r];
    }

    public function testBookingsRaiseTheDayItsDishesAndTheStockThreshold(): void
    {
        $today = $this->owner->getCafe()->businessDay();
        // 100 expressos (150 DT) et 10 clients chaque jour : 15 DT par personne
        for ($i = 1; $i <= 28; ++$i) {
            $this->sale($today->modify("-$i days")->format('Y-m-d'), 100);
        }
        $em = static::getContainer()->get(EntityManagerInterface::class);
        $cafe = $em->find(\App\Entity\Cafe::class, $this->owner->getCafe()->getId());
        $em->getConnection()->executeStatement('UPDATE cash_closure SET covers = 10 WHERE cafe_id = ?', [$cafe->getId()]);
        $em->getConnection()->executeStatement("UPDATE product SET quantity = 5000, min_threshold = 1000 WHERE name = 'Café en grain' AND cafe_id = ?", [$cafe->getId()]);
        // Un jour sans fête parmi les trois prochains
        $day = null;
        foreach ([1, 2, 3] as $n) {
            $d = $today->modify("+$n days");
            if ('12-31' !== $d->format('m-d') && !isset(\App\Service\Payroll\TunisianHolidays::forYear((int) $d->format('Y'))[$d->format('Y-m-d')])) {
                $day = $d;
                break;
            }
        }
        [$before] = $this->comingDays(3);
        $date = $day->format('Y-m-d');
        self::assertSame([150_000, 150_000, null, 10], [$before[$date]['usual'], $before[$date]['expected'], $before[$date]['reason'], $before[$date]['customers']]);

        $em->clear();
        $cafe = $em->find(\App\Entity\Cafe::class, $cafe->getId());
        // 5 personnes réservées, d'habitude aucune : 5 × 15 DT de plus
        $booking = new \App\Entity\Reservation($cafe, 'Amel', '98765432', 5, $day->modify('+20 hours'), 90, null, 'staff');
        $em->persist($booking);
        $em->flush();
        [$days, $r] = $this->comingDays(3);
        self::assertSame([225_000, 'bookings', 5, 15], [$days[$date]['expected'], $days[$date]['reason'], $days[$date]['guests'], $days[$date]['customers']]);
        self::assertSame(['Expresso', 150], [$days[$date]['dishes'][0]['name'], $days[$date]['dishes'][0]['quantity']]);
        // Aujourd'hui, 3 jours et la moitié d'une journée en plus : 4,5 × 1,4 kg, et 1 kg de réserve
        $coffee = self::byName($r['products'], 'Café en grain', 'product');
        self::assertSame([6_300, 7_300, 2_300], [$coffee['need'], $coffee['forecastThreshold'], $coffee['missing']]);
        self::assertSame(2_300, self::byName(array_merge(...array_column($this->api('GET', '/api/purchase-order?days=3'), 'lines')), 'Café en grain', 'product')['suggested']);

        // L'objectif fixé l'emporte, donne les plats à l'équipe et change le besoin en stock
        $this->api('PUT', '/api/analytics/forecast/goal', ['date' => $date, 'revenueTarget' => 300_000]);
        self::assertResponseIsSuccessful();
        [$days] = $this->comingDays(3);
        self::assertSame([300_000, 225_000, 'goal', 200], [$days[$date]['target'], $days[$date]['expected'], $days[$date]['reason'], $days[$date]['dishes'][0]['quantity']]);
        $goal = $this->api('GET', '/api/team-goals?date='.$date)['day'];
        self::assertSame([300_000, 'Expresso', 200], [$goal['revenueTarget'], $goal['items'][0]['name'], $goal['items'][0]['target']]);
        // Changer le montant change aussi les plats, sans perdre le choix du gérant
        $this->api('PUT', '/api/analytics/forecast/goal', ['date' => $date, 'revenueTarget' => 150_000]);
        self::assertSame(100, $this->api('GET', '/api/team-goals?date='.$date)['day']['items'][0]['target']);
        $this->api('PUT', '/api/analytics/forecast/goal', ['date' => $date, 'revenueTarget' => null]);
        self::assertNull($this->api('GET', '/api/team-goals?date='.$date)['day']);
        // Un jour passé ne reçoit pas d'objectif ici
        $this->api('PUT', '/api/analytics/forecast/goal', ['date' => $today->modify('-1 day')->format('Y-m-d'), 'revenueTarget' => 150_000]);
        self::assertResponseStatusCodeSame(422);
    }

    public function testNewYearsEveFollowsLastYearOrAsksTheOwner(): void
    {
        $demand = static::getContainer()->get(\App\Service\Analytics\DemandForecast::class);
        $cafe = $this->owner->getCafe();
        $today = new \DateTimeImmutable('2026-12-27');
        $eve = new \DateTimeImmutable('2026-12-31');
        foreach (['2026-12-24', '2026-12-17', '2026-12-10', '2026-12-03'] as $d) {
            $this->sale($d, 100);
        }
        $d = $demand->days($cafe, $eve, $eve, $today)['2026-12-31'];
        self::assertSame(['Réveillon du 31 décembre', null, true, 150_000], [$d['event'], $d['lastYear'], $d['needsEstimate'], $d['expected']]);

        // L'an dernier : 80 % de plus que les mercredis d'avant
        foreach (['2025-12-24', '2025-12-17', '2025-12-10'] as $d) {
            $this->sale($d, 100);
        }
        $this->sale('2025-12-31', 180);
        $d = $demand->days($cafe, $eve, $eve, $today)['2026-12-31'];
        self::assertSame([1.8, false, 'event', 270_000], [$d['lastYear'], $d['needsEstimate'], $d['reason'], $d['expected']]);
    }

    public function testSupplierPriceRiseNamesTheArticles(): void
    {
        $coffee = array_column($this->api('GET', '/api/products'), 'id', 'name')['Café en grain'];
        $supplier = $this->api('POST', '/api/suppliers', ['name' => 'Torréfaction du Sud'])['id'];
        $buy = function (string $number, string $date, int $price) use ($coffee, $supplier): void {
            $id = $this->upload('/api/invoices')['id'];
            $this->api('PUT', '/api/invoices/'.$id, ['supplierId' => $supplier, 'number' => $number, 'issuedOn' => $date, 'totalExclTax' => 2 * $price, 'totalVat' => 0, 'totalInclTax' => 2 * $price,
                'lines' => [['designation' => 'Café 1 kg', 'quantity' => 2, 'unit' => 'u', 'unitPrice' => $price, 'total' => 2 * $price, 'productId' => $coffee, 'conversion' => 1000]]]);
            $this->api('POST', '/api/invoices/'.$id.'/validate');
            self::assertResponseIsSuccessful();
        };
        $buy('A-1', (new \DateTimeImmutable('-20 days'))->format('Y-m-d'), 32_000);
        self::assertSame([], $this->api('GET', '/api/price-alerts'));
        $buy('A-2', (new \DateTimeImmutable('-2 days'))->format('Y-m-d'), 36_000);
        $rises = $this->api('GET', '/api/price-alerts');
        self::assertCount(1, $rises);
        self::assertSame(['Café en grain', 12.5, 36_000, 32_000, 'Torréfaction du Sud'], [$rises[0]['product'], $rises[0]['percent'], $rises[0]['price'], $rises[0]['previousPrice'], $rises[0]['supplier']]);
        // 14 g à 4 millimes de plus le gramme : 56 millimes par expresso
        self::assertSame(56, self::byName($rises[0]['articles'], 'Expresso', 'article')['extraCost']);
        self::assertSame($rises, $this->api('GET', '/api/alerts')['priceRises']);

        // Baisse de prix ensuite : plus d'alerte
        $buy('A-3', (new \DateTimeImmutable('-1 day'))->format('Y-m-d'), 33_000);
        self::assertSame([], $this->api('GET', '/api/price-alerts'));
    }

    public function testTeamReportComparesProductsTeamAndSales(): void
    {
        $monday = new \DateTimeImmutable('monday this week');
        $sami = $this->api('POST', '/api/employees', ['name' => 'Sami', 'monthlySalary' => 900_000, 'salaryBasis' => 'net'])['id'];
        self::assertResponseIsSuccessful();
        foreach ([7, 14, 21, 28, 35] as $n) {
            $date = $monday->modify("-$n days")->format('Y-m-d');
            $this->sale($date, 100);
            $this->api('POST', '/api/shifts', ['employeeId' => $sami, 'date' => $date, 'start' => '08:00', 'end' => '16:00']);
        }
        $r = $this->api('GET', '/api/analytics/team');
        self::assertResponseIsSuccessful();
        self::assertCount(8, $r['weeks']);
        $week = $r['weeks'][7];
        self::assertSame($monday->modify('-7 days')->format('Y-m-d'), $week['weekStart']);
        self::assertSame(150_000, $week['sales']);
        self::assertGreaterThan(0, $week['minutes']);
        self::assertSame((int) round(150_000 * 60 / $week['minutes']), $week['salesPerHour']);
        self::assertSame($week['salesPerHour'], $r['weekdays'][0]['salesPerHour']);
        self::assertNull($r['weekdays'][1]['salesPerHour']);
        self::assertGreaterThan(0, $week['staffPercent']);
        self::assertSame(null === $week['materialPercent'] ? null : round($week['materialPercent'] + $week['staffPercent'], 1), $week['primePercent']);
        self::assertCount(14, $r['forecast']);
        self::assertNull($r['accuracy']['errorPercent']); // moins de 5 jours à comparer
    }
}
