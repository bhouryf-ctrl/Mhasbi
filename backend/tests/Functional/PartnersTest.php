<?php

namespace App\Tests\Functional;

use App\Entity\Cafe;
use App\Entity\User;
use App\Enum\AccountRole;
use Doctrine\ORM\EntityManagerInterface;
use Symfony\Component\PasswordHasher\Hasher\UserPasswordHasherInterface;

/**
 * Partenaires et remises : calcul (%, montant, portée, plafond), conditions, caisse attendue sans fausse fuite,
 * chiffre d'affaires net, facturation au mois et « à encaisser », menu en ligne, rôles et formules.
 */
final class PartnersTest extends ApiTestCase
{
    private User $owner;

    /** @var array<string, int> */
    private array $articles;

    private function em(): EntityManagerInterface
    {
        return static::getContainer()->get(EntityManagerInterface::class);
    }

    private function setUpCafe(): void
    {
        $this->owner = $this->createCafe('Café Partenaires');
        $this->loginAs($this->owner);
        $this->articles = array_column($this->api('GET', '/api/articles'), 'id', 'name');
        $this->api('PATCH', '/api/articles/'.$this->articles['Expresso'], ['salePrice' => 2_000]);
        $this->api('PATCH', '/api/articles/'.$this->articles['Cappuccino'], ['salePrice' => 4_000]);
    }

    private function member(AccountRole $role): User
    {
        $user = new User(sprintf('m-%s@example.test', bin2hex(random_bytes(4))), $this->em()->find(Cafe::class, $this->owner->getCafe()->getId()), $role);
        $user->setPassword(static::getContainer()->get(UserPasswordHasherInterface::class)->hashPassword($user, self::PASSWORD));
        $this->em()->persist($user);
        $this->em()->flush();

        return $user;
    }

    /** @return array<string, mixed> */
    private function partner(array $fields): array
    {
        $p = $this->api('POST', '/api/partners', $fields + ['name' => 'Orange', 'code' => 'ORANGE20', 'discountType' => 'percent', 'discountValue' => 20]);
        self::assertResponseStatusCodeSame(201);

        return $p;
    }

    private function lines(int $expresso, int $cappuccino = 0): array
    {
        return array_values(array_filter([
            ['articleId' => $this->articles['Expresso'], 'quantity' => $expresso],
            ['articleId' => $this->articles['Cappuccino'], 'quantity' => $cappuccino],
        ], static fn ($l) => $l['quantity'] > 0));
    }

    public function testPercentDiscountWithScopeAndCap(): void
    {
        $this->setUpCafe();
        $this->partner(['scope' => 'articles', 'scopeItems' => [$this->articles['Cappuccino']], 'cap' => 1_500]);

        // 20 % sur les cappuccinos seulement : 2 × 4 DT → 1,600 DT, plafonné à 1,500 DT
        $q = $this->api('POST', '/api/partners/lookup', ['code' => 'orange20', 'lines' => $this->lines(1, 2)]);
        self::assertTrue($q['ok']);
        self::assertSame([10_000, 1_500, 8_500], [$q['normal'], $q['discount'], $q['paid']]);

        // Aucun article concerné : refusé
        $q = $this->api('POST', '/api/partners/lookup', ['code' => 'ORANGE20', 'lines' => $this->lines(2)]);
        self::assertFalse($q['ok']);
        self::assertStringContainsString('Aucun de ces articles', $q['errors'][0]);

        // Code inconnu
        self::assertStringContainsString('inconnu', $this->api('POST', '/api/partners/lookup', ['code' => 'NOPE'])['errors'][0]);
    }

    public function testFixedDiscountConditionsAndUsesPerDay(): void
    {
        $this->setUpCafe();
        $p = $this->partner(['code' => 'CLUB', 'discountType' => 'fixed', 'discountValue' => 1_000, 'usesPerDay' => 1]);

        $use = $this->api('POST', '/api/partners/apply', ['code' => 'CLUB', 'lines' => $this->lines(2)]);
        self::assertResponseStatusCodeSame(201);
        self::assertSame([4_000, 1_000, 3_000], [$use['normal'], $use['discount'], $use['paid']]);
        // Une fois par jour pour ce code
        $this->api('POST', '/api/partners/apply', ['code' => 'CLUB', 'lines' => $this->lines(1)]);
        self::assertResponseStatusCodeSame(422);

        // Hors dates : refusé
        $this->api('PUT', '/api/partners/'.$p['id'], ['usesPerDay' => null, 'startsOn' => (new \DateTimeImmutable('+3 days'))->format('Y-m-d')]);
        $q = $this->api('POST', '/api/partners/lookup', ['code' => 'CLUB', 'lines' => $this->lines(1)]);
        self::assertFalse($q['ok']);

        // Pas aujourd'hui (jour de la semaine) : refusé
        $other = (int) (new \DateTimeImmutable())->format('N') % 7 + 1;
        $this->api('PUT', '/api/partners/'.$p['id'], ['startsOn' => null, 'days' => [$other]]);
        self::assertFalse($this->api('POST', '/api/partners/lookup', ['code' => 'CLUB', 'lines' => $this->lines(1)])['ok']);

        // Arrêté : refusé
        $this->api('PUT', '/api/partners/'.$p['id'], ['days' => [], 'active' => false]);
        self::assertFalse($this->api('POST', '/api/partners/lookup', ['code' => 'CLUB', 'lines' => $this->lines(1)])['ok']);
    }

    public function testMembersOnlyByCardOrPhone(): void
    {
        $this->setUpCafe();
        $p = $this->partner(['code' => 'ECOLE', 'membersOnly' => true]);
        $r = $this->api('POST', '/api/partners/'.$p['id'].'/members', ['text' => "Nom;Téléphone\nSami Ben Ali;98 123 456\nLeila;+216 22 333 444\nSami bis;98123456\n;"]);
        self::assertSame(['added' => 2, 'skipped' => 1], $r);
        $members = $this->api('GET', '/api/partners/'.$p['id'].'/members');
        self::assertCount(2, $members);

        // Le code seul ne suffit pas : il faut la carte ou le téléphone d'un membre
        self::assertFalse($this->api('POST', '/api/partners/lookup', ['code' => 'ECOLE', 'lines' => $this->lines(1)])['ok']);
        $byPhone = $this->api('POST', '/api/partners/lookup', ['code' => '98 123 456', 'lines' => $this->lines(1)]);
        self::assertTrue($byPhone['ok']);
        self::assertSame('Sami Ben Ali', $byPhone['member']);
        $card = self::byName($members, 'Leila')['cardCode'];
        self::assertSame('Leila', $this->api('POST', '/api/partners/lookup', ['code' => $card, 'lines' => $this->lines(1)])['member']);
    }

    public function testDiscountLowersExpectedCashNetRevenueAndIsNeverALeak(): void
    {
        $this->setUpCafe();
        $this->partner([]);
        $day = (new \DateTimeImmutable('today'))->format('Y-m-d');

        // Pendant le service : un client Orange prend 2 cappuccinos (8 DT, remise 1,600 DT)
        $this->api('POST', '/api/partners/apply', ['code' => 'ORANGE20', 'lines' => $this->lines(0, 2), 'register' => 'Service']);
        self::assertResponseStatusCodeSame(201);

        // Fin de service : 5 expressos et 2 cappuccinos comptés au prix normal (18 DT), 16,400 DT dans le tiroir
        $c = $this->api('POST', '/api/closures/count', ['register' => 'Service', 'businessDate' => $day, 'lines' => $this->lines(5, 2), 'countedCash' => 16_400]);
        self::assertResponseStatusCodeSame(201);
        self::assertSame(18_000, $c['totalCollected']);
        self::assertSame(1_600, $c['partnerDiscount']);
        self::assertSame(16_400, $c['expectedCash']);
        self::assertSame(0, $c['cashGap']);
        self::assertSame(16_400, $c['netCollected']);

        // Marges : les ventes sont comptées remise déduite (16,400 DT TTC, pas 18 DT)
        $profit = $this->api('GET', '/api/reports/profit?month='.substr($day, 0, 7));
        $vat = array_column($this->api('GET', '/api/articles'), 'vatRate', 'name')['Expresso'];
        self::assertEqualsWithDelta(16_400 * 100 / (100 + $vat), $profit['month']['revenueExclTax'], 2);

        // Ma journée, résumé du soir, banque et caisse : chiffre net et ligne « Remises partenaires »
        $dayReport = $this->api('GET', '/api/day?date='.$day);
        self::assertSame(16_400, $dayReport['revenue']);
        self::assertSame(1_600, $dayReport['partnerDiscounts']);
        $evening = $this->api('GET', '/api/evening-summary?date='.$day)['summary'];
        self::assertSame(1_600, $evening['partners']['discount']);
        self::assertStringContainsString('Remises partenaires', $evening['text']);
        $treasury = $this->api('GET', '/api/treasury');
        self::assertSame(['discount' => 1_600, 'count' => 1, 'toCollect' => 0], $treasury['partners']);
        self::assertSame([], array_values(array_filter($treasury['cashGaps'], static fn ($g) => 0 !== $g['gap'])));

        // Passage annulé (erreur de saisie) : la caisse attendue revient au prix normal
        $use = $this->api('GET', '/api/partners/uses')['uses'][0];
        $this->api('DELETE', '/api/partners/uses/'.$use['id']);
        self::assertResponseIsSuccessful();
        $c = $this->api('GET', '/api/closures/'.$c['id']);
        self::assertSame([0, 18_000, -1_600], [$c['partnerDiscount'], $c['expectedCash'], $c['cashGap']]);
    }

    public function testMonthlyBillingIsToCollectThenSettled(): void
    {
        $this->setUpCafe();
        $p = $this->partner(['code' => 'BANQUE', 'name' => 'Banque du Sud', 'discountValue' => 10, 'payment' => 'monthly']);
        $day = (new \DateTimeImmutable('today'))->format('Y-m-d');
        $this->api('POST', '/api/partners/apply', ['code' => 'BANQUE', 'lines' => $this->lines(2, 1)]);

        // Facturé au partenaire : rien n'entre dans le tiroir pour ce passage (8 DT normal, 7,200 DT à facturer)
        $c = $this->api('POST', '/api/closures/count', ['register' => 'Service', 'businessDate' => $day, 'lines' => $this->lines(2, 1), 'countedCash' => 0]);
        self::assertSame([800, 8_000, 0, 0], [$c['partnerDiscount'], $c['partnerDeduction'], $c['expectedCash'], $c['cashGap']]);

        $list = $this->api('GET', '/api/partners');
        self::assertSame(7_200, $list['kpis']['toCollect']);
        self::assertSame(7_200, self::byName($list['partners'], 'Banque du Sud')['toCollect']);

        $report = $this->api('GET', '/api/partners/'.$p['id'].'/report');
        self::assertSame([1, 7_200, 7_200], [$report['uses'], $report['toBill'], $report['toCollect']]);
        self::assertStringContainsString('à facturer à Banque du Sud', $report['sentence']);
        $this->rawGet('/api/partners/'.$p['id'].'/report?format=html');
        self::assertResponseIsSuccessful();
        self::assertStringContainsString('Montant à régler par Banque du Sud', (string) $this->client->getResponse()->getContent());

        $this->api('PUT', '/api/treasury/opening', ['cash' => 0, 'bank' => 0]);
        self::assertSame(['settled' => 1, 'amount' => 7_200], $this->api('POST', '/api/partners/'.$p['id'].'/settle', []));
        self::assertSame(0, $this->api('GET', '/api/partners')['kpis']['toCollect']);
        $movements = array_column($this->api('GET', '/api/treasury')['movements'], 'label');
        self::assertContains('Partenaire Banque du Sud (facture du mois)', $movements);
    }

    public function testTableMenuDiscountIsCheckedThenAppliedAtValidation(): void
    {
        $this->setUpCafe();
        $this->partner([]);
        $tables = $this->api('PUT', '/api/tables', ['count' => 2, 'taxId' => '1234567/A/M/000']);
        $path = parse_url($tables['tables'][0]['url'], \PHP_URL_PATH);

        $this->logout();
        $this->client->request('GET', $path);
        $html = (string) $this->client->getResponse()->getContent();
        self::assertStringContainsString('J&#039;ai une remise partenaire', $html);
        preg_match('/const session = "([^"]+)"/', $html, $m);
        $post = fn (string $uri, array $body) => [$this->client->request('POST', $uri, server: ['CONTENT_TYPE' => 'application/json'], content: json_encode($body)), json_decode((string) $this->client->getResponse()->getContent(), true)][1];

        $check = $post($path.'/partner', ['code' => 'ORANGE20', 'lines' => $this->lines(0, 1)]);
        self::assertSame([true, 'Orange', 800, 3_200], [$check['ok'], $check['partner'], $check['discount'], $check['paid']]);
        self::assertArrayNotHasKey('member', $check);
        // Mauvais code : la commande ne part pas, le client corrige
        $bad = $post($path.'/orders', ['lines' => $this->lines(0, 1), 'session' => $m[1], 'partner' => 'FAUX']);
        self::assertStringContainsString('Remise partenaire', implode(' ', $bad['errors']));
        $order = $post($path.'/orders', ['lines' => $this->lines(0, 1), 'session' => $m[1], 'partner' => 'ORANGE20']);
        self::assertTrue($order['partner']);

        // Validée et payée par carte : la carte n'a pris que 3,200 DT, la vente du jour garde le prix normal
        $this->loginAs($this->owner);
        $pending = $this->api('GET', '/api/orders?status=pending')[0];
        $this->api('POST', '/api/orders/'.$pending['id'].'/validate');
        $this->api('POST', '/api/orders/'.$pending['id'].'/served', ['payment' => 'card']);
        $sale = array_values(array_filter($this->api('GET', '/api/closures'), static fn ($c) => 'Commandes à table' === $c['register']))[0];
        self::assertSame([4_000, 800, 3_200, 0, 3_200], [$sale['totalCollected'], $sale['partnerDiscount'], $sale['cardAmount'], $sale['expectedCash'], $sale['netCollected']]);
        self::assertSame('menu', $this->api('GET', '/api/partners/uses')['uses'][0]['source']);

        // Commande annulée : le passage partenaire disparaît
        $this->api('POST', '/api/orders/'.$pending['id'].'/cancel', ['reason' => 'Erreur']);
        self::assertSame([], $this->api('GET', '/api/partners/uses')['uses']);
    }

    public function testEmployeeAppliesButCannotManagePartners(): void
    {
        $this->setUpCafe();
        $p = $this->partner([]);
        $this->loginAs($this->member(AccountRole::Employee));
        self::assertTrue($this->api('POST', '/api/partners/lookup', ['code' => 'ORANGE20', 'lines' => $this->lines(1)])['ok']);
        $this->api('POST', '/api/partners/apply', ['code' => 'ORANGE20', 'lines' => $this->lines(1)]);
        self::assertResponseStatusCodeSame(201);
        foreach ([['GET', '/api/partners'], ['POST', '/api/partners'], ['PUT', '/api/partners/'.$p['id']], ['GET', '/api/partners/'.$p['id'].'/report']] as [$method, $uri]) {
            $this->api($method, $uri, 'GET' === $method ? null : ['name' => 'X']);
            self::assertResponseStatusCodeSame(403, $method.' '.$uri);
        }
        // Le gérant crée et modifie
        $this->loginAs($this->member(AccountRole::Manager));
        $this->api('PUT', '/api/partners/'.$p['id'], ['discountValue' => 15]);
        self::assertResponseIsSuccessful();
        // Code déjà pris
        $this->api('POST', '/api/partners', ['name' => 'Autre', 'code' => 'ORANGE20', 'discountType' => 'percent', 'discountValue' => 5]);
        self::assertResponseStatusCodeSame(422);
    }

    public function testEssentielPlanIsLocked(): void
    {
        $this->setUpCafe();
        $cafe = $this->em()->find(Cafe::class, $this->owner->getCafe()->getId());
        $admin = new User(sprintf('admin-%s@example.test', bin2hex(random_bytes(4))), null);
        $admin->setPassword(static::getContainer()->get(UserPasswordHasherInterface::class)->hashPassword($admin, self::PASSWORD));
        $this->em()->persist($admin);
        $this->em()->flush();
        $this->loginAs($admin);
        $this->api('PATCH', '/api/admin/cafes/'.$cafe->getId(), ['plan' => 'essentiel', 'planEndsOn' => (new \DateTimeImmutable('+30 days'))->format('Y-m-d')]);
        self::assertResponseIsSuccessful();
        $this->loginAs($this->owner);
        $this->api('GET', '/api/partners');
        self::assertResponseStatusCodeSame(403);
        $this->api('POST', '/api/partners/lookup', ['code' => 'X']);
        self::assertResponseStatusCodeSame(403);
        self::assertContains('partners', $this->api('GET', '/api/me')['lockedFeatures']);
    }
}
