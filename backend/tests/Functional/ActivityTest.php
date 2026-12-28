<?php

namespace App\Tests\Functional;

use App\Entity\Cafe;
use App\Entity\Reservation;
use App\Entity\User;
use App\Enum\BusinessType;
use App\Enum\Feature;
use App\Service\Billing\Subscriptions;
use App\Service\Reservations\Reservations;
use App\Service\Trade\Lexicon;
use Doctrine\ORM\EntityManagerInterface;
use PHPUnit\Framework\Attributes\DataProvider;
use Symfony\Bundle\FrameworkBundle\Console\Application;
use Symfony\Component\Console\Tester\CommandTester;

/** Les fonctions et les mots suivent l'activité : le tableau validé (docs/FONCTIONS_PAR_ACTIVITE.md). */
final class ActivityTest extends ApiTestCase
{
    private const ESSENTIEL = ['public_menu', 'purchase_order', 'exports', 'sales_count'];
    private const PRO = ['public_menu', 'purchase_order', 'exports', 'photo_reading', 'ticket_reading', 'sales_count', 'handover', 'treasury', 'accounting', 'analytics', 'express_order', 'register', 'reservations', 'leak_control', 'evening_summary', 'partners', 'loyalty'];
    private const COMPLET = [...self::PRO, 'planning', 'payroll', 'leak_team'];

    /** Fonctions absentes, activité par activité */
    private const ABSENT = [
        'cafe' => ['reservations'],
        'tea_room' => [],
        'restaurant' => [],
        'bakery' => ['express_order', 'reservations'],
        'grocery' => ['handover', 'express_order', 'reservations'],
        'shop' => ['handover', 'express_order', 'reservations'],
        'other' => ['handover', 'express_order', 'reservations'],
    ];

    /** Fonctions ouvertes en plus par l'Essentiel, activité par activité */
    private const ESSENTIEL_EXTRA = ['cafe' => ['ticket_reading', 'planning'], 'tea_room' => ['ticket_reading', 'register', 'planning'], 'bakery' => ['register'], 'shop' => ['register']];

    /** Cafés et salons de thé : planning dès l'Essentiel, comptabilité en Premium */
    private static function pro(BusinessType $type): array
    {
        return \in_array($type, [BusinessType::Cafe, BusinessType::TeaRoom], true) ? [...array_diff(self::PRO, ['accounting']), 'planning'] : self::PRO;
    }

    private function em(): EntityManagerInterface
    {
        return static::getContainer()->get(EntityManagerInterface::class);
    }

    private function plan(User $owner, string $code, string $endsOn = '+20 days'): void
    {
        $em = $this->em();
        $em->find(Cafe::class, $owner->getCafe()->getId())->setPlan(static::getContainer()->get(Subscriptions::class)->plan($code), new \DateTimeImmutable($endsOn));
        $em->flush();
    }

    private function createAdmin(): User
    {
        $em = $this->em();
        $admin = new User('editeur-'.bin2hex(random_bytes(3)).'@example.test', null);
        $admin->setPassword(static::getContainer()->get('security.user_password_hasher')->hashPassword($admin, self::PASSWORD));
        $em->persist($admin);
        $em->flush();

        return $admin;
    }

    /** @return iterable<string, array{BusinessType}> */
    public static function activities(): iterable
    {
        foreach (BusinessType::cases() as $type) {
            yield $type->value => [$type];
        }
    }

    #[DataProvider('activities')]
    public function testEachPlanOpensExactlyTheFunctionsOfTheActivity(BusinessType $type): void
    {
        $owner = $this->createCafe('Établissement '.$type->value, type: $type);
        $absent = self::ABSENT[$type->value];
        foreach (['essentiel' => [...self::ESSENTIEL, ...self::ESSENTIEL_EXTRA[$type->value] ?? []], 'pro' => self::pro($type), 'complet' => self::COMPLET] as $code => $features) {
            $this->plan($owner, $code);
            $this->loginAs($owner);
            $me = $this->api('GET', '/api/me');
            $open = array_values(array_diff($features, $absent));
            self::assertEqualsCanonicalizing($open, array_keys($me['features'], true, true), $code);
            // Absente, pas cadenassée
            self::assertEqualsCanonicalizing(array_values(array_diff(self::COMPLET, $features, $absent)), $me['lockedFeatures'], $code);
            self::assertSame([], array_intersect($me['lockedFeatures'], $absent));
        }

        $page = $this->api('GET', '/api/subscription');
        self::assertSame([], array_intersect($absent, array_column($page['features'], 'key')));
        foreach ($page['plans'] as $plan) {
            self::assertSame([], array_intersect($absent, $plan['features']));
        }
        self::assertStringNotContainsString('formule', implode(' ', $this->refusals($absent)));

        // Formule terminée : comme avant, et rien d'une autre activité dans les cadenas
        $this->plan($owner, 'complet', '-1 day');
        $me = $this->api('GET', '/api/me');
        self::assertNotContains(true, $me['features']);
        self::assertEqualsCanonicalizing(array_values(array_diff(self::COMPLET, $absent)), $me['lockedFeatures']);
        self::assertStringNotContainsString('formule', implode(' ', $this->refusals($absent)));
    }

    /** Adresses directes des fonctions absentes : refusées, sans conseiller une formule. @return list<string> */
    private function refusals(array $absent): array
    {
        $messages = [];
        $paths = ['reservations' => ['/api/reservations'], 'express_order' => ['/api/tables', '/api/orders'], 'handover' => ['/api/handover']];
        foreach ($absent as $key) {
            foreach ($paths[$key] as $path) {
                $answer = $this->api('GET', $path);
                self::assertResponseStatusCodeSame(403, $path);
                $messages[] = $answer['errors'][0];
            }
        }
        if (\in_array('reservations', $absent, true)) {
            self::assertContains('Les réservations ne sont pas proposées pour votre activité.', $messages);
        }

        return $messages;
    }

    #[DataProvider('activities')]
    public function testTrialPlanIsOneTheActivityCanChoose(BusinessType $type): void
    {
        $owner = $this->createCafe(type: $type);
        self::assertTrue($owner->getCafe()->getPlan()->isOfferedTo($type));
        self::assertTrue($owner->getCafe()->isPlanTrial());
    }

    public function testCafeKeepsTablesAndTheirQrCodesInEverySalesMode(): void
    {
        $owner = $this->createCafe('Café des Tables');
        $this->loginAs($owner);
        $this->api('PUT', '/api/tables', ['count' => 4]);
        self::assertResponseIsSuccessful();
        foreach (['tables', 'count', 'register', 'room'] as $mode) {
            $this->api('PATCH', '/api/settings', ['salesMode' => $mode]);
            self::assertResponseIsSuccessful();
            self::assertCount(4, $this->api('GET', '/api/tables')['tables'], $mode);
            self::assertTrue($this->api('GET', '/api/me')['managesTables']);
        }
        $this->plan($owner, 'essentiel');
        self::assertFalse($this->api('GET', '/api/me')['managesTables']);
        $this->api('GET', '/api/tables');
        self::assertResponseStatusCodeSame(403);
    }

    public function testSalesModeWithTablesBecomesAValidOneWhenTheActivityHasNone(): void
    {
        $cafe = new Cafe('Test', BusinessType::Cafe);
        foreach (['room' => 'register', 'tables' => null, 'count' => 'count', 'register' => 'register'] as $stored => $expected) {
            $cafe->setSalesMode($stored);
            self::assertSame($stored, $cafe->setBusinessType(BusinessType::Cafe)->getSalesMode());
            self::assertSame($expected, $cafe->setBusinessType(BusinessType::Bakery)->getSalesMode());
        }

        $this->loginAs($this->createCafe('Boulangerie', type: BusinessType::Bakery));
        $refused = $this->api('PATCH', '/api/settings', ['salesMode' => 'room']);
        self::assertResponseStatusCodeSame(422);
        self::assertStringContainsString('pour votre activité', $refused['errors'][0]);
    }

    public function testCustomerPagesOfACafeAnswerSimply(): void
    {
        $owner = $this->createCafe('Café Fermé Aux Réservations');
        $cafe = $owner->getCafe();
        $r = new Reservation($cafe, 'Amel', '98765432', 2, Reservations::now()->modify('+2 days'), 90, null, 'online');
        $r->setStatus(Reservation::CONFIRMED, null);
        $this->em()->persist($r);
        $this->em()->flush();
        $base = '/menu/'.$cafe->getMenuToken();

        $this->client->request('GET', $base);
        self::assertResponseIsSuccessful();
        self::assertStringNotContainsStringIgnoringCase('réserv', str_replace('Fermé Aux Réservations', '', html_entity_decode((string) $this->client->getResponse()->getContent())));
        foreach (['/reserver', '/reservations/'.$r->getTrackingToken()] as $path) {
            $this->client->request('GET', $base.$path);
            self::assertResponseStatusCodeSame(410);
            self::assertStringContainsString('Cet établissement ne prend pas de réservations en ligne.', (string) $this->client->getResponse()->getContent());
        }
        $this->client->request('POST', $base.'/reservations', server: ['CONTENT_TYPE' => 'application/json'], content: '{}');
        self::assertResponseStatusCodeSame(410);
        self::assertSame(['Cet établissement ne prend pas de réservations en ligne.'], json_decode((string) $this->client->getResponse()->getContent(), true)['errors']);

        // La réservation reste dans la base, et l'éditeur la voit avant la mise en ligne
        $tester = new CommandTester((new Application(static::$kernel))->find('app:activity-impact'));
        $tester->execute([]);
        $tester->assertCommandIsSuccessful();
        self::assertStringContainsString($r->getStartsAt()->format('d/m/Y H:i'), $tester->getDisplay());
        self::assertStringNotContainsString('98765432', $tester->getDisplay());
        $tester->execute(['--contacts' => true]);
        self::assertStringContainsString('98765432', $tester->getDisplay());
        self::assertSame(1, $this->em()->getRepository(Reservation::class)->count(['cafe' => $cafe]));
    }

    public function testEditorChangesTheActivityAfterSeeingWhatItDoes(): void
    {
        $owner = $this->createCafe('Salon Mal Rangé');
        $id = $owner->getCafe()->getId();
        $this->plan($owner, 'pro');
        $this->loginAs($owner);
        $before = [$this->api('GET', '/api/products'), $this->api('GET', '/api/recipes')];
        $this->api('PUT', '/api/admin/cafes/'.$id.'/activity', ['businessType' => 'tea_room', 'from' => 'cafe', 'confirmed' => true]);
        self::assertResponseStatusCodeSame(403);

        $this->loginAs($this->createAdmin());
        $list = $this->api('GET', '/api/admin/cafes');
        $feature = array_column($list['features'], null, 'key');
        self::assertSame(['restaurant', 'tea_room'], $feature['reservations']['activities']);
        self::assertNotContains('reservations', $list['plans'][1]['activityFeatures']['cafe']);
        // Ouvrir une fonction hors activité par erreur : refusé
        $this->api('PATCH', '/api/admin/cafes/'.$id, ['features' => ['reservations' => true]]);
        self::assertResponseStatusCodeSame(422);

        $preview = $this->api('GET', '/api/admin/cafes/'.$id.'/activity?to=tea_room');
        self::assertSame([['Réservations'], []], [$preview['opens'], $preview['closes']]);
        $plan = static::getContainer()->get(Subscriptions::class)->plan('pro');
        self::assertSame([$plan->price('month', BusinessType::Cafe), $plan->price('month', BusinessType::TeaRoom)], [$preview['priceBefore']['month'], $preview['priceAfter']['month']]);
        $this->api('PUT', '/api/admin/cafes/'.$id.'/activity', ['businessType' => 'tea_room', 'from' => 'cafe']);
        self::assertResponseStatusCodeSame(422);
        $this->api('PUT', '/api/admin/cafes/'.$id.'/activity', ['businessType' => 'tea_room', 'from' => 'shop', 'confirmed' => true]);
        self::assertResponseStatusCodeSame(422);
        $done = $this->api('PUT', '/api/admin/cafes/'.$id.'/activity', ['businessType' => 'tea_room', 'from' => 'cafe', 'confirmed' => true]);
        self::assertResponseIsSuccessful();
        self::assertTrue($done['cafe']['features']['reservations']);
        self::assertSame('pro', $done['cafe']['subscription']['plan']);

        $this->loginAs($owner);
        self::assertSame($before, [$this->api('GET', '/api/products'), $this->api('GET', '/api/recipes')]);
        $this->api('GET', '/api/reservations');
        self::assertResponseIsSuccessful();
    }

    #[DataProvider('activities')]
    public function testWordsOfTheActivity(BusinessType $type): void
    {
        $this->loginAs($this->createCafe('Test des mots', type: $type));
        $words = $this->api('GET', '/api/me')['words'];
        self::assertSame(Lexicon::for($type), $words);
        self::assertEqualsCanonicalizing(array_keys(Lexicon::for(BusinessType::Restaurant)), array_keys($words));
        $text = json_encode($words, \JSON_UNESCAPED_UNICODE);
        if (BusinessType::Restaurant !== $type) {
            self::assertDoesNotMatchRegularExpression('/\bplats?\b|\bcuisine/iu', $text);
        }
        if (BusinessType::Cafe !== $type) {
            self::assertDoesNotMatchRegularExpression('/\b(le|du|votre) café\b/iu', $text);
        }
        self::assertDoesNotMatchRegularExpression('/\bde le\b|\bà le\b|\ble [ée]picerie|\bde les\b/iu', $text);
        if (!\in_array('reservations', self::ABSENT[$type->value], true)) {
            self::assertStringContainsString('réservations', $text);
        } else {
            self::assertStringNotContainsStringIgnoringCase('réserv', $text);
        }
    }

    public function testLocationIsReachableWithoutTables(): void
    {
        $this->loginAs($this->createCafe('Épicerie', type: BusinessType::Grocery));
        self::assertNull($this->api('GET', '/api/location')['location']);
        $saved = $this->api('PUT', '/api/location', ['location' => ['latitude' => 36.8, 'longitude' => 10.18]]);
        self::assertResponseIsSuccessful();
        self::assertEqualsWithDelta(36.8, $saved['location']['latitude'], 0.001);
        self::assertNull($this->api('PUT', '/api/location', ['location' => null])['location']);
    }

    public function testTheSingleRuleSaysTheValidatedTable(): void
    {
        foreach (BusinessType::cases() as $type) {
            self::assertEqualsCanonicalizing(self::ABSENT[$type->value], array_values(array_diff(array_column(Feature::cases(), 'value'), array_map(static fn (Feature $f) => $f->value, Feature::forActivity($type)))));
        }
    }

    public function testBakerySellsAtTheTillWithTheFirstPlan(): void
    {
        $owner = $this->createCafe('Boulangerie du Coin', type: BusinessType::Bakery);
        $this->plan($owner, 'essentiel');
        $this->loginAs($owner);
        $this->api('PATCH', '/api/settings', ['salesMode' => 'register']);
        self::assertResponseIsSuccessful();
        $article = $this->api('POST', '/api/articles', ['name' => 'Baguette maison', 'category' => 'Pains', 'salePrice' => 190])['id'];
        $this->api('POST', '/api/till/sell', ['lines' => [['articleId' => $article, 'quantity' => 2]], 'payment' => 'cash']);
        self::assertResponseStatusCodeSame(201);
        $this->api('GET', '/api/fiscal');
        self::assertResponseIsSuccessful();
        self::assertContains('register', array_column($this->api('GET', '/api/subscription')['plans'], 'features', 'code')['essentiel']);

        // Un café en Essentiel garde le cadenas
        $cafe = $this->createCafe('Café du Coin');
        $this->plan($cafe, 'essentiel');
        $this->loginAs($cafe);
        $this->api('GET', '/api/till');
        self::assertResponseStatusCodeSame(403);
    }

    public function testEditorChoosesTheExtraFunctionsOfAnActivity(): void
    {
        $this->loginAs($this->createAdmin());
        $before = array_column($this->api('GET', '/api/admin/cafes')['plans'], null, 'code')['essentiel'];
        $base = array_intersect_key($before, ['name' => 1, 'tagline' => 1, 'monthlyPrice' => 1, 'yearlyPrice' => 1]);
        try {
            $after = $this->api('PUT', '/api/admin/plans/essentiel', $base + ['extraFeatures' => ['grocery' => ['register'], 'shop' => []]]);
            self::assertEquals(['bakery' => ['register'], 'grocery' => ['register'], 'cafe' => ['ticket_reading', 'planning'], 'tea_room' => ['ticket_reading', 'register', 'planning']], $after['extraFeatures']);
            self::assertContains('register', $after['activityFeatures']['grocery']);
            self::assertNotContains('register', $after['activityFeatures']['shop']);
            $this->api('PUT', '/api/admin/plans/essentiel', $base + ['extraFeatures' => ['bakery' => ['reservations']]]);
            self::assertResponseStatusCodeSame(422);
            // Sans le champ : rien ne change
            self::assertSame($after['extraFeatures'], $this->api('PUT', '/api/admin/plans/essentiel', $base)['extraFeatures']);
        } finally {
            $this->api('PUT', '/api/admin/plans/essentiel', $base + ['extraFeatures' => ['bakery' => ['register'], 'shop' => ['register'], 'grocery' => []]]);
        }
    }

    /** L'Essentiel d'un salon de thé vend à la caisse ; celui d'un café ou d'un salon prépare le planning, embauche comprise. */
    public function testCafesAndTeaRoomsPlanTheirTeamWithTheFirstPlan(): void
    {
        foreach ([BusinessType::Cafe, BusinessType::TeaRoom] as $type) {
            $owner = $this->createCafe('Coin '.$type->value, type: $type);
            $this->plan($owner, 'essentiel');
            $this->loginAs($owner);
            $this->api('GET', '/api/team-hr');
            self::assertResponseIsSuccessful();
            $employee = $this->api('POST', '/api/employees', ['name' => 'Sami'])['id'];
            self::assertResponseStatusCodeSame(201);
            $this->api('POST', '/api/shifts', ['employeeId' => $employee, 'date' => date('Y-m-d'), 'start' => '06:00', 'end' => '14:00']);
            self::assertResponseStatusCodeSame(201);
            $this->api('GET', '/api/planning');
            self::assertResponseIsSuccessful();
            $this->api('GET', '/api/till');
            self::assertResponseStatusCodeSame(BusinessType::TeaRoom === $type ? 200 : 403);
        }
    }

    /** Un client déjà en Pro garde la comptabilité ; un nouveau client Pro la trouve en Premium. */
    public function testProCustomersOfBeforeKeepTheirAccounting(): void
    {
        $owner = $this->createCafe('Café fidèle');
        $this->plan($owner, 'pro');
        $this->loginAs($owner);
        $error = $this->api('GET', '/api/accounting/ledger');
        self::assertResponseStatusCodeSame(403);
        self::assertStringContainsString('formule Premium', $error['errors'][0]);
        self::assertNotContains('accounting', array_column($this->api('GET', '/api/subscription')['plans'], 'features', 'code')['pro']);

        $cafe = $this->em()->find(Cafe::class, $owner->getCafe()->getId());
        $cafe->keepFeatures($cafe->getPlan(), [Feature::Accounting]);
        $this->em()->flush();
        $this->api('GET', '/api/accounting/ledger');
        self::assertResponseIsSuccessful();
        self::assertContains('accounting', array_column($this->api('GET', '/api/subscription')['plans'], 'features', 'code')['pro']);

        // Rien de plus dans une formule plus petite
        $this->plan($owner, 'essentiel');
        $this->api('GET', '/api/accounting/ledger');
        self::assertResponseStatusCodeSame(403);
    }

    public function testEditorRemovesAFunctionForOneActivity(): void
    {
        $this->loginAs($this->createAdmin());
        $before = array_column($this->api('GET', '/api/admin/cafes')['plans'], null, 'code')['pro'];
        $base = array_intersect_key($before, ['name' => 1, 'tagline' => 1, 'monthlyPrice' => 1, 'yearlyPrice' => 1]);
        self::assertEquals(['cafe' => ['accounting'], 'tea_room' => ['accounting']], $before['withoutFeatures']);
        try {
            $after = $this->api('PUT', '/api/admin/plans/pro', $base + ['withoutFeatures' => ['cafe' => [], 'bakery' => ['accounting']]]);
            self::assertContains('accounting', $after['activityFeatures']['cafe']);
            self::assertNotContains('accounting', $after['activityFeatures']['bakery']);
            self::assertEquals($after['withoutFeatures'], $this->api('PUT', '/api/admin/plans/pro', $base)['withoutFeatures']);
        } finally {
            $this->api('PUT', '/api/admin/plans/pro', $base + ['withoutFeatures' => ['cafe' => ['accounting'], 'bakery' => []]]);
        }
    }
}
