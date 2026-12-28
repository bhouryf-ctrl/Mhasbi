<?php

namespace App\Tests\Functional;

use App\Entity\User;
use App\Enum\BusinessType;
use Doctrine\ORM\EntityManagerInterface;
use Symfony\Component\PasswordHasher\Hasher\UserPasswordHasherInterface;

/**
 * Abonnements : essai à la création, demande du propriétaire, validation du paiement dans le back-office,
 * fonctionnalités ouvertes selon la formule.
 */
final class SubscriptionTest extends ApiTestCase
{
    private function createAdmin(): User
    {
        $container = static::getContainer();
        $admin = new User(sprintf('admin-%s@example.test', bin2hex(random_bytes(4))), null);
        $admin->setPassword($container->get(UserPasswordHasherInterface::class)->hashPassword($admin, self::PASSWORD));
        $em = $container->get(EntityManagerInterface::class);
        $em->persist($admin);
        $em->flush();

        return $admin;
    }

    public function testNewCafeStartsWithAThirtyDayTrialOfEverything(): void
    {
        $owner = $this->createCafe('Café en essai');
        $this->loginAs($owner);
        $me = $this->api('GET', '/api/me');
        self::assertSame(['complet', true, true, 30], [$me['subscription']['plan'], $me['subscription']['trial'], $me['subscription']['active'], $me['subscription']['daysLeft']]);
        self::assertSame([], $me['lockedFeatures']);
        self::assertSame(['reservations'], array_keys($me['features'], false, true));

        $page = $this->api('GET', '/api/subscription');
        self::assertSame(['essentiel', 'pro', 'complet'], array_column($page['plans'], 'code'));
        // Un café ne prend pas de réservations : la fonction n'existe pas dans son tableau (voir ActivityTest)
        // Le tableau des formules : noms, phrases « pour qui », prix et fonctions de chacune, dans l'ordre de la page
        self::assertSame(['Essentiel', 'Pro', 'Premium'], array_column($page['plans'], 'name'));
        self::assertSame([
            'Pour le gérant qui veut maîtriser son stock et ses achats.',
            'Pour un établissement avec une équipe en service.',
            "Pour gérer toute l'équipe, jusqu'à la paie.",
        ], array_column($page['plans'], 'tagline'));
        self::assertSame([[29000, 290000], [59000, 590000], [99000, 990000]], array_map(static fn (array $p) => [$p['monthlyPrice'], $p['yearlyPrice']], $page['plans']));
        self::assertSame(['public_menu', 'purchase_order', 'exports', 'photo_reading', 'ticket_reading', 'sales_count', 'handover', 'treasury', 'accounting', 'analytics', 'express_order', 'register', 'leak_control', 'evening_summary', 'partners', 'loyalty', 'planning', 'payroll', 'leak_team'], array_column($page['features'], 'key'));
        self::assertSame(['public_menu', 'purchase_order', 'exports', 'ticket_reading', 'sales_count', 'planning'], $page['plans'][0]['features']);
        self::assertSame(['public_menu', 'purchase_order', 'exports', 'photo_reading', 'ticket_reading', 'sales_count', 'handover', 'treasury', 'analytics', 'express_order', 'register', 'leak_control', 'evening_summary', 'partners', 'loyalty', 'planning'], $page['plans'][1]['features']);
        self::assertSame(array_column($page['features'], 'key'), $page['plans'][2]['features']);
        self::assertSame(['transfer', 'd17', 'cash'], array_column($page['methods'], 'key'));
        self::assertNotSame('', $page['paymentInstructions']);
    }

    public function testOwnerRequestsAPlanAndTheEditorConfirmsThePayment(): void
    {
        $owner = $this->createCafe('Café abonné');
        $cafeId = $owner->getCafe()->getId();
        $this->loginAs($owner);

        $this->api('POST', '/api/subscription/requests', ['plan' => 'pro', 'period' => 'week', 'method' => 'd17']);
        self::assertResponseStatusCodeSame(422);
        $request = $this->api('POST', '/api/subscription/requests', ['plan' => 'pro', 'period' => 'year', 'method' => 'transfer', 'reference' => 'VIR 1234']);
        self::assertResponseStatusCodeSame(201);
        self::assertSame(['pending', 590_000], [$request['status'], $request['amount']]);
        // Une seule demande en attente à la fois
        $this->api('POST', '/api/subscription/requests', ['plan' => 'complet', 'period' => 'month', 'method' => 'cash']);
        self::assertResponseStatusCodeSame(422);
        self::assertTrue($this->api('GET', '/api/me')['subscription']['pendingRequest']);

        $this->loginAs($this->createAdmin());
        $list = $this->api('GET', '/api/admin/cafes');
        self::assertGreaterThanOrEqual(1, $list['pendingRequests']);
        $pending = array_values(array_filter($this->api('GET', '/api/admin/requests?status=pending'), static fn (array $r) => $r['cafeId'] === $cafeId));
        self::assertCount(1, $pending);
        $confirmed = $this->api('POST', '/api/admin/requests/'.$pending[0]['id'].'/confirm');
        // Payé pendant l'essai : l'essai Premium continue, la formule Pro prend le relais à sa fin
        $trialEnd = new \DateTimeImmutable('today +29 days');
        self::assertSame(['confirmed', 'complet', true], [$confirmed['status'], $confirmed['subscription']['plan'], $confirmed['subscription']['trial']]);
        self::assertSame(['pro', $trialEnd->modify('+1 day')->format('Y-m-d'), $trialEnd->modify('+1 year')->format('Y-m-d')],
            [$confirmed['subscription']['next']['plan'], $confirmed['subscription']['next']['startsOn'], $confirmed['subscription']['next']['endsOn']]);
        $this->api('POST', '/api/admin/requests/'.$pending[0]['id'].'/confirm');
        self::assertResponseStatusCodeSame(422);
        // Fin de l'essai (avancée par l'éditeur) : la formule payée commence
        $this->api('PATCH', '/api/admin/cafes/'.$cafeId, ['planEndsOn' => (new \DateTimeImmutable('yesterday'))->format('Y-m-d')]);
        $expected = $trialEnd->modify('+1 year')->format('Y-m-d');

        // Formule Pro : planning et paie fermés, proposés avec un cadenas ; le refus nomme la formule
        $this->loginAs($owner);
        $me = $this->api('GET', '/api/me');
        self::assertSame(['accounting', 'payroll', 'leak_team'], $me['lockedFeatures']);
        self::assertTrue($me['features']['treasury']);
        $refused = $this->api('GET', '/api/payroll');
        self::assertResponseStatusCodeSame(403);
        self::assertStringContainsString('formule Premium', $refused['errors'][0]);
        // Paie fermée : le salaire n'est plus montré
        $employee = $this->api('POST', '/api/employees', ['name' => 'Sami', 'monthlySalary' => 900_000]);
        self::assertNull($employee['monthlySalary']);

        // Renouvellement de la même formule : la période s'ajoute à la fin
        $again = $this->api('POST', '/api/subscription/requests', ['plan' => 'pro', 'period' => 'month', 'method' => 'cash']);
        $this->loginAs($this->createAdmin());
        $renewed = $this->api('POST', '/api/admin/requests/'.$again['id'].'/confirm');
        self::assertSame(['pro', false], [$renewed['subscription']['plan'], $renewed['subscription']['trial']]);
        self::assertSame((new \DateTimeImmutable($expected))->modify('+1 day +1 month -1 day')->format('Y-m-d'), $renewed['subscription']['endsOn']);
    }

    public function testPricesFollowTheActivity(): void
    {
        $grid = function (BusinessType $type): array {
            $owner = $this->createCafe('Établissement '.$type->value);
            $owner->getCafe()->setBusinessType($type);
            static::getContainer()->get(EntityManagerInterface::class)->flush();
            $this->loginAs($owner);

            return array_column($this->api('GET', '/api/subscription')['plans'], 'monthlyPrice', 'code');
        };
        self::assertSame(['essentiel' => 29_000, 'pro' => 59_000, 'complet' => 99_000], $grid(BusinessType::Cafe));
        self::assertSame(['essentiel' => 29_000, 'pro' => 69_000, 'complet' => 109_000], $grid(BusinessType::TeaRoom));
        self::assertSame(['essentiel' => 29_000, 'pro' => 59_000, 'complet' => 99_000], $grid(BusinessType::Bakery));
        // Pas encore de prix propre : le prix général
        foreach ([BusinessType::Grocery, BusinessType::Shop, BusinessType::Other] as $type) {
            self::assertSame(['essentiel' => 29_000, 'pro' => 69_000, 'complet' => 99_000], $grid($type));
        }
        // Restaurant : pas d'Essentiel, ni sur la page ni par une demande directe
        self::assertSame(['pro' => 79_000, 'complet' => 129_000], $grid(BusinessType::Restaurant));
        $refused = $this->api('POST', '/api/subscription/requests', ['plan' => 'essentiel', 'period' => 'month', 'method' => 'cash']);
        self::assertResponseStatusCodeSame(422);
        self::assertStringContainsString('pas proposée pour votre activité', $refused['errors'][0]);
        $request = $this->api('POST', '/api/subscription/requests', ['plan' => 'complet', 'period' => 'year', 'method' => 'cash']);
        self::assertSame(1_290_000, $request['amount']);
    }

    public function testARestaurantAlreadyOnEssentielCanRenewItAndIsSentToPro(): void
    {
        $owner = $this->createCafe('Restaurant en Essentiel');
        $owner->getCafe()->setBusinessType(BusinessType::Restaurant);
        static::getContainer()->get(EntityManagerInterface::class)->flush();
        $this->loginAs($this->createAdmin());
        $this->api('PATCH', '/api/admin/cafes/'.$owner->getCafe()->getId(), ['plan' => 'essentiel', 'planEndsOn' => (new \DateTimeImmutable('today +5 days'))->format('Y-m-d')]);
        $this->loginAs($owner);
        self::assertSame(['essentiel', 'pro', 'complet'], array_column($this->api('GET', '/api/subscription')['plans'], 'code'));
        self::assertSame(29_000, $this->api('POST', '/api/subscription/requests', ['plan' => 'essentiel', 'period' => 'month', 'method' => 'cash'])['amount']);
    }

    public function testEditorChangesThePriceOfOneActivity(): void
    {
        $this->loginAs($this->createAdmin());
        $before = array_column($this->api('GET', '/api/admin/cafes')['plans'], null, 'code')['pro'];
        self::assertSame(100, $before['photosPerMonth']);
        $base = array_diff_key($before, ['activityPrices' => 1, 'photosPerMonth' => 1]);
        $after = $this->api('PUT', '/api/admin/plans/pro', $base + ['photosPerMonth' => null, 'activityPrices' => ['grocery' => ['offered' => true, 'monthlyPrice' => 39_000, 'yearlyPrice' => 390_000], 'cafe' => ['offered' => true]]]);
        self::assertSame(39_000, $after['activityPrices']['grocery']['monthlyPrice']);
        self::assertArrayNotHasKey('cafe', $after['activityPrices']);
        self::assertSame($before['activityPrices']['restaurant'], $after['activityPrices']['restaurant']);
        self::assertNull($after['photosPerMonth']);
        $this->api('PUT', '/api/admin/plans/pro', $base + ['activityPrices' => ['garage' => ['offered' => false]]]);
        self::assertResponseStatusCodeSame(422);
        // Une ancienne version de l'application n'envoie pas ces champs : ils restent
        self::assertSame(39_000, $this->api('PUT', '/api/admin/plans/pro', $base)['activityPrices']['grocery']['monthlyPrice']);
    }

    public function testAnalyticsComeWithProAndAccountingWithPremium(): void
    {
        $owner = $this->createCafe('Café en Essentiel');
        $cafeId = $owner->getCafe()->getId();
        $this->loginAs($this->createAdmin());
        $this->api('PATCH', '/api/admin/cafes/'.$cafeId, ['plan' => 'essentiel', 'planEndsOn' => (new \DateTimeImmutable('today +20 days'))->format('Y-m-d')]);

        $this->loginAs($owner);
        foreach (['/api/analytics/sales' => 'Pro', '/api/analytics/seasons' => 'Pro', '/api/accounting/ledger' => 'Premium'] as $path => $plan) {
            $error = $this->api('GET', $path);
            self::assertResponseStatusCodeSame(403);
            self::assertStringContainsString('formule '.$plan, $error['errors'][0]);
        }
        // Le bilan du mois (avec la TVA) reste dans l'Essentiel
        $this->api('GET', '/api/reports/month');
        self::assertResponseIsSuccessful();

        $this->loginAs($this->createAdmin());
        $this->api('PATCH', '/api/admin/cafes/'.$cafeId, ['plan' => 'pro']);
        $this->loginAs($owner);
        $this->api('GET', '/api/analytics/seasons');
        self::assertResponseIsSuccessful();
        $this->api('GET', '/api/accounting/ledger');
        self::assertResponseStatusCodeSame(403);
    }

    public function testUpgradeKeepsTheDaysPaidAndDowngradeWaitsForTheEnd(): void
    {
        $owner = $this->createCafe('Café qui change de formule');
        $cafeId = $owner->getCafe()->getId();
        $admin = $this->createAdmin();
        $this->loginAs($admin);
        // Pro payé, 10 jours restants
        $this->api('PATCH', '/api/admin/cafes/'.$cafeId, ['plan' => 'pro', 'planEndsOn' => (new \DateTimeImmutable('today +9 days'))->format('Y-m-d')]);

        // Passage au Premium : commence aujourd'hui, les 10 jours à 59 DT valent 5 jours à 99 DT
        $this->loginAs($owner);
        $up = $this->api('POST', '/api/subscription/requests', ['plan' => 'complet', 'period' => 'month', 'method' => 'd17']);
        $this->loginAs($admin);
        $done = $this->api('POST', '/api/admin/requests/'.$up['id'].'/confirm')['subscription'];
        self::assertSame(['complet', (new \DateTimeImmutable('today +1 month -1 day +5 days'))->format('Y-m-d'), null], [$done['plan'], $done['endsOn'], $done['next']]);

        // Retour à l'Essentiel : il prend le relais à la fin du Premium déjà payé
        $this->loginAs($owner);
        $down = $this->api('POST', '/api/subscription/requests', ['plan' => 'essentiel', 'period' => 'month', 'method' => 'cash']);
        $this->loginAs($admin);
        $later = $this->api('POST', '/api/admin/requests/'.$down['id'].'/confirm')['subscription'];
        self::assertSame(['complet', 'essentiel'], [$later['plan'], $later['next']['plan']]);
        self::assertSame((new \DateTimeImmutable($done['endsOn']))->modify('+1 day')->format('Y-m-d'), $later['next']['startsOn']);

        // Une autre formule ne peut pas s'intercaler tant qu'une suite est prévue ; l'éditeur peut annuler la suite
        $this->loginAs($owner);
        $other = $this->api('POST', '/api/subscription/requests', ['plan' => 'pro', 'period' => 'month', 'method' => 'cash']);
        $this->loginAs($admin);
        $this->api('POST', '/api/admin/requests/'.$other['id'].'/confirm');
        self::assertResponseStatusCodeSame(422);
        $this->api('PATCH', '/api/admin/cafes/'.$cafeId, ['nextPlan' => null]);
        self::assertResponseIsSuccessful();
        $this->api('POST', '/api/admin/requests/'.$other['id'].'/confirm');
        self::assertResponseIsSuccessful();
    }

    public function testFifteenDaysAfterTheEndTheDataCanOnlyBeRead(): void
    {
        $owner = $this->createCafe('Café fini');
        $cafeId = $owner->getCafe()->getId();
        $admin = $this->createAdmin();
        $endedOn = function (string $day) use ($admin, $cafeId, $owner): void {
            $this->loginAs($admin);
            $this->api('PATCH', '/api/admin/cafes/'.$cafeId, ['planEndsOn' => (new \DateTimeImmutable($day))->format('Y-m-d')]);
            $this->loginAs($owner);
        };

        // Fini depuis 15 jours : dernier jour où l'on peut encore saisir
        $endedOn('today -15 days');
        $state = $this->api('GET', '/api/me')['subscription'];
        self::assertSame([false, false, (new \DateTimeImmutable('tomorrow'))->format('Y-m-d')], [$state['active'], $state['readOnly'], $state['readOnlyFrom']]);
        $this->api('POST', '/api/products', ['name' => 'Sucre', 'baseUnit' => 'kg']);
        self::assertNotSame(403, $this->client->getResponse()->getStatusCode());

        // Le lendemain : tout se lit, rien ne se saisit
        $endedOn('today -16 days');
        self::assertTrue($this->api('GET', '/api/me')['subscription']['readOnly']);
        foreach (['/api/stock', '/api/invoices', '/api/closures', '/api/reports/month', '/api/subscription'] as $path) {
            $this->api('GET', $path);
            self::assertResponseIsSuccessful($path);
        }
        foreach ([['POST', '/api/products'], ['POST', '/api/%69nvoices'], ['PATCH', '/api/settings'], ['POST', '/api/accounts'], ['POST', '/api/day/close']] as [$method, $path]) {
            $refused = $this->api($method, $path, ['name' => 'X']);
            self::assertResponseStatusCodeSame(403, $path);
            self::assertStringContainsString('abonnement est terminé', $refused['errors'][0]);
        }

        // Payer reste possible, et rouvre tout
        $demand = $this->api('POST', '/api/subscription/requests', ['plan' => 'pro', 'period' => 'month', 'method' => 'cash']);
        self::assertResponseStatusCodeSame(201);
        $this->loginAs($admin);
        $this->api('POST', '/api/admin/requests/'.$demand['id'].'/confirm');
        $this->loginAs($owner);
        $state = $this->api('GET', '/api/me')['subscription'];
        self::assertSame([true, false, null], [$state['active'], $state['readOnly'], $state['readOnlyFrom']]);
        $this->api('PATCH', '/api/me', ['name' => 'Sami']);
        self::assertResponseIsSuccessful();
    }

    public function testEditorChangesPlansAndExpiredSubscriptionsKeepOnlyTheBasics(): void
    {
        $owner = $this->createCafe('Café échu');
        $cafeId = $owner->getCafe()->getId();
        $this->loginAs($this->createAdmin());

        $plans = array_column($this->api('GET', '/api/admin/cafes')['plans'], null, 'code');
        $essentiel = $plans['essentiel'];
        $updated = $this->api('PUT', '/api/admin/plans/essentiel', ['name' => 'Essentiel', 'tagline' => $essentiel['tagline'], 'monthlyPrice' => 35_000, 'yearlyPrice' => 350_000, 'features' => [...$essentiel['features'], 'handover']]);
        self::assertSame(35_000, $updated['monthlyPrice']);
        self::assertContains('handover', $updated['features']);
        $this->api('PUT', '/api/admin/plans/essentiel', $essentiel + ['monthlyPrice' => $essentiel['monthlyPrice']]);
        $this->api('PUT', '/api/admin/settings', ['paymentInstructions' => 'RIB 00 000 0000000000000 00']);
        self::assertSame('RIB 00 000 0000000000000 00', $this->api('GET', '/api/admin/cafes')['paymentInstructions']);

        // Abonnement échu : seuls les écrans de base restent ouverts
        $this->api('PATCH', '/api/admin/cafes/'.$cafeId, ['planEndsOn' => (new \DateTimeImmutable('yesterday'))->format('Y-m-d')]);
        $this->loginAs($owner);
        $me = $this->api('GET', '/api/me');
        self::assertFalse($me['subscription']['active']);
        self::assertNotContains(true, $me['features']);
        $this->api('GET', '/api/stock');
        self::assertResponseIsSuccessful();
        $this->api('GET', '/api/treasury');
        self::assertResponseStatusCodeSame(403);
        self::assertSame('RIB 00 000 0000000000000 00', $this->api('GET', '/api/subscription')['paymentInstructions']);
    }
}
