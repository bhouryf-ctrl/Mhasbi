<?php

namespace App\Tests\Functional;

use App\Entity\User;
use App\Enum\AccountRole;
use Doctrine\ORM\EntityManagerInterface;
use Symfony\Component\PasswordHasher\Hasher\UserPasswordHasherInterface;

/**
 * Contrôles relevés par l'audit de sécurité : formules contournées par une adresse codée,
 * déconnexion côté serveur, droits du gérant, valeurs absurdes, mots de passe trop simples.
 */
final class SecurityTest extends ApiTestCase
{
    private function member(User $owner, AccountRole $role, string $email): User
    {
        $container = static::getContainer();
        $user = new User($email, $owner->getCafe(), $role);
        $user->setPassword($container->get(UserPasswordHasherInterface::class)->hashPassword($user, self::PASSWORD));
        $em = $container->get(EntityManagerInterface::class);
        $em->persist($user);
        $em->flush();

        return $user;
    }

    public function testAnEncodedAddressDoesNotOpenAFeatureOutsideThePlan(): void
    {
        $owner = $this->createCafe('Café en Essentiel');
        $cafe = $owner->getCafe();
        $em = static::getContainer()->get(EntityManagerInterface::class);
        $cafe->setPlan($em->getRepository(\App\Entity\Plan::class)->findOneBy(['code' => 'essentiel']), new \DateTimeImmutable('+10 days'));
        $em->flush();
        $this->loginAs($owner);

        foreach (['/api/treasury', '/api/%74reasury', '/api/payrol%6C', '/api/accountin%67/ledger', '/api/expense%73', '/api/handove%72'] as $uri) {
            $this->rawGet($uri);
            self::assertResponseStatusCodeSame(403, $uri);
        }
        $this->api('POST', '/api/expense%73', ['label' => 'Contournement', 'amountExclTax' => 1000]);
        self::assertResponseStatusCodeSame(403);
    }

    public function testLogoutRevokesTheTokenOnTheServer(): void
    {
        $owner = $this->createCafe();
        $this->loginAs($owner);
        $this->api('GET', '/api/me');
        self::assertResponseIsSuccessful();
        $this->api('POST', '/api/logout');
        self::assertResponseStatusCodeSame(204);
        $this->api('GET', '/api/me');
        self::assertResponseStatusCodeSame(401);
    }

    public function testPayrollAndOpeningBalancesAreForTheOwnerOnly(): void
    {
        $owner = $this->createCafe('Café avec gérant');
        $manager = $this->member($owner, AccountRole::Manager, sprintf('gerant-%s@example.test', bin2hex(random_bytes(4))));
        $this->loginAs($owner);
        $employee = $this->api('POST', '/api/employees', ['name' => 'Sami', 'monthlySalary' => 900_000]);
        self::assertSame(900_000, $employee['monthlySalary']);

        $this->loginAs($manager);
        $me = $this->api('GET', '/api/me');
        self::assertFalse($me['features']['payroll']);
        $this->api('GET', '/api/payroll');
        self::assertResponseStatusCodeSame(403);
        $this->api('POST', '/api/salary-payments', ['employeeId' => $employee['id'], 'amount' => 500_000]);
        self::assertResponseStatusCodeSame(403);
        $this->api('PUT', '/api/treasury/opening', ['cash' => 1, 'bank' => 1]);
        self::assertResponseStatusCodeSame(403);
        $this->api('GET', '/api/treasury');
        self::assertResponseIsSuccessful();
        // Le gérant gère le planning sans voir ni changer les salaires
        $seen = array_column($this->api('GET', '/api/employees'), null, 'id')[$employee['id']];
        self::assertNull($seen['monthlySalary']);
        $this->api('PUT', '/api/employees/'.$employee['id'], ['name' => 'Sami', 'monthlySalary' => 9_999_000]);
        self::assertResponseIsSuccessful();
        $this->loginAs($owner);
        self::assertSame(900_000, array_column($this->api('GET', '/api/employees'), null, 'id')[$employee['id']]['monthlySalary']);
    }

    public function testAbsurdValuesAreRefusedWithAClearMessage(): void
    {
        $this->loginAs($this->createCafe());
        $this->api('PUT', '/api/treasury/opening', ['cash' => 0, 'bank' => 0, 'startsOn' => "2026-12-01\0"]);
        self::assertResponseStatusCodeSame(422);
        $supplier = $this->api('POST', '/api/suppliers', ['name' => "Fournisseur\0 du port\x07"]);
        self::assertSame('Fournisseur du port', $supplier['name']);
    }

    public function testTooSimplePasswordsAreRefused(): void
    {
        foreach (['aaaaaaaaaaaa', 'motdepasse12', 'azerty123456', 'salah.ben.ali'] as $password) {
            $refused = $this->api('POST', '/api/register', ['name' => 'Café test', 'businessType' => 'cafe', 'email' => 'salah.ben.ali@example.test', 'password' => $password]);
            self::assertResponseStatusCodeSame(422, $password);
            self::assertNotEmpty($refused['errors']);
        }
    }
}
