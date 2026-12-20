<?php

namespace App\Tests\Functional;

use App\Entity\User;
use Doctrine\ORM\EntityManagerInterface;
use Symfony\Component\PasswordHasher\Hasher\UserPasswordHasherInterface;

/**
 * Back-office de l'éditeur (fonctionnalités par établissement), réglages de départ
 * et corrections issues du rapport de test (montants, dates, connexion, doublons).
 */
final class BackOfficeAndRulesTest extends ApiTestCase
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

    public function testAdminGivesAForgetfulOwnerATemporaryPassword(): void
    {
        $owner = $this->createCafe('Café Oublieux');
        $this->loginAs($this->createAdmin());
        $reset = $this->api('POST', '/api/admin/cafes/'.$owner->getCafe()->getId().'/owner-password');
        self::assertResponseIsSuccessful();
        self::assertSame($owner->getEmail(), $reset['email']);

        $this->logout();
        $login = $this->api('POST', '/api/login', ['email' => $owner->getEmail(), 'password' => $reset['temporaryPassword']]);
        self::assertResponseIsSuccessful();
        $this->useToken($login['token']);
        self::assertTrue($this->api('GET', '/api/me')['mustChangePassword']);
    }

    public function testAdminOpensAndClosesFeaturesPerEstablishment(): void
    {
        $owner = $this->createCafe('Café du Back-office');
        $cafeId = $owner->getCafe()->getId();

        // Un propriétaire n'a pas accès au back-office
        $this->loginAs($owner);
        $this->api('GET', '/api/admin/cafes');
        self::assertResponseStatusCodeSame(403);
        self::assertTrue($this->api('GET', '/api/me')['features']['planning']);

        $this->loginAs($this->createAdmin());
        $me = $this->api('GET', '/api/me');
        self::assertSame('admin', $me['role']);
        $list = $this->api('GET', '/api/admin/cafes');
        self::assertContains('planning', array_column($list['features'], 'key'));
        $cafe = self::byName($list['cafes'], 'Café du Back-office');
        self::assertSame([$owner->getEmail(), 1, true], [$cafe['owner'], $cafe['accounts'], $cafe['features']['sales_count']]);

        $updated = $this->api('PATCH', '/api/admin/cafes/'.$cafeId, ['features' => ['planning' => false, 'sales_count' => false]]);
        self::assertSame([false, false, true], [$updated['features']['planning'], $updated['features']['sales_count'], $updated['features']['treasury']]);
        $this->api('PATCH', '/api/admin/cafes/'.$cafeId, ['features' => ['inconnue' => false]]);
        self::assertResponseStatusCodeSame(422);
        // Le back-office ne voit pas les données des établissements
        $this->api('GET', '/api/dashboard');
        self::assertResponseStatusCodeSame(403);

        // Côté établissement : la fonction fermée est cachée et refusée
        $this->loginAs($owner);
        $me = $this->api('GET', '/api/me');
        self::assertSame([false, false], [$me['features']['planning'], $me['canCountSales']]);
        $refused = $this->api('GET', '/api/planning');
        self::assertResponseStatusCodeSame(403);
        self::assertStringContainsString('Planning et présence', $refused['errors'][0]);
        $this->api('GET', '/api/closures/count-sheet');
        self::assertResponseStatusCodeSame(403);
        $this->api('GET', '/api/treasury');
        self::assertResponseIsSuccessful();
    }

    public function testNewEstablishmentStartsWithTheTearoomSettings(): void
    {
        $this->loginAs($this->createCafe());
        self::assertTrue($this->api('GET', '/api/me')['canCountSales']);
        $rules = $this->api('GET', '/api/planning/rules');
        self::assertSame(['Matin', 'Soir'], array_column($rules['shifts'], 'label'));
        self::assertSame(['Caissier', 'Serveur', 'Comptoiriste'], array_column($rules['shifts'][0]['posts'], 'name'));
        self::assertTrue(self::byName($this->api('GET', '/api/products'), 'Canette de soda')['shiftCheck']);

        // Un gérant créé ensuite reçoit le comptage des ventes
        $manager = $this->api('POST', '/api/accounts', ['email' => 'nouveau-gerant@example.test', 'role' => 'manager']);
        self::assertContains($manager['account']['id'], $this->api('GET', '/api/me')['salesCountAccountIds']);
    }

    public function testAmountsMustBePositiveAndReasonable(): void
    {
        $this->loginAs($this->createCafe());
        $closure = $this->upload('/api/closures', 1, ['register' => 'Matin', 'businessDate' => (new \DateTimeImmutable('yesterday'))->format('Y-m-d')]);
        $this->api('PUT', '/api/closures/'.$closure['id'], ['totalCollected' => -999_000]);
        self::assertResponseStatusCodeSame(422);
        $this->api('PUT', '/api/closures/'.$closure['id'], ['countedCash' => -1]);
        self::assertResponseStatusCodeSame(422);

        $article = self::byName($this->api('GET', '/api/articles'), 'Expresso');
        $this->api('PATCH', '/api/articles/'.$article['id'], ['salePrice' => -5000]);
        self::assertResponseStatusCodeSame(422);
        $error = $this->api('PATCH', '/api/articles/'.$article['id'], ['salePrice' => 99_999_999_999]);
        self::assertResponseStatusCodeSame(422);
        self::assertStringContainsString('trop grand', $error['errors'][0]);

        $category = self::byName($this->api('GET', '/api/expense-categories'), 'Loyer');
        $this->api('POST', '/api/expenses', ['categoryId' => $category['id'], 'amountExclTax' => 10_000, 'date' => '1800-01-01']);
        self::assertResponseStatusCodeSame(422);
        $this->api('GET', '/api/day?date=2026-02-30');
        self::assertResponseStatusCodeSame(422);
        $this->api('PUT', '/api/employees/abc', ['name' => 'X']);
        self::assertResponseStatusCodeSame(404);
    }

    public function testLoginIgnoresCaseAndErrorsStayInFrench(): void
    {
        $owner = $this->createCafe();
        $this->logout();
        $this->api('POST', '/api/login', ['email' => mb_strtoupper($owner->getEmail()), 'password' => self::PASSWORD]);
        self::assertResponseIsSuccessful();

        $this->client->request('POST', '/api/login', ['email' => 'x'], server: ['CONTENT_TYPE' => 'application/x-www-form-urlencoded']);
        self::assertResponseStatusCodeSame(400);
        self::assertStringContainsString('JSON', (string) $this->client->getResponse()->getContent());

        $this->logout();
        $error = $this->api('GET', '/api/dashboard');
        self::assertResponseStatusCodeSame(401);
        self::assertSame(['Connexion requise.'], $error['errors']);
    }

    public function testHandoverCannotBeRecordedTwice(): void
    {
        $this->loginAs($this->createCafe());
        $soda = self::byName($this->api('GET', '/api/products'), 'Canette de soda');
        $this->api('POST', '/api/inventory', ['counts' => [['productId' => $soda['id'], 'counted' => 40]]]);
        $handover = ['service' => 'Matin', 'counts' => [['productId' => $soda['id'], 'remaining' => 37, 'broken' => 1]]];
        $this->api('POST', '/api/handover', $handover);
        self::assertResponseIsSuccessful();
        $this->api('POST', '/api/handover', $handover);
        self::assertResponseStatusCodeSame(422);
        $handover['service'] = 'matin';
        $this->api('POST', '/api/handover', $handover);
        self::assertResponseStatusCodeSame(422);
    }

    public function testPasswordChangeClosesOtherSessions(): void
    {
        $owner = $this->createCafe();
        $this->loginAs($owner);
        $this->client->request('POST', '/api/login', server: ['CONTENT_TYPE' => 'application/json'], content: json_encode(['email' => $owner->getEmail(), 'password' => self::PASSWORD]));
        $other = json_decode((string) $this->client->getResponse()->getContent(), true)['token'];

        $this->api('PATCH', '/api/me', ['currentPassword' => self::PASSWORD, 'newPassword' => 'un-autre-mot-de-passe']);
        self::assertResponseIsSuccessful();
        $this->api('GET', '/api/me');
        self::assertResponseIsSuccessful();
        $this->useToken($other);
        $this->api('GET', '/api/me');
        self::assertResponseStatusCodeSame(401);
    }

    public function testDocumentListsArePaginated(): void
    {
        $this->loginAs($this->createCafe());
        $this->api('GET', '/api/closures?page=1');
        self::assertResponseIsSuccessful();
        self::assertSame('0', $this->client->getResponse()->headers->get('X-Has-More'));
    }
}
