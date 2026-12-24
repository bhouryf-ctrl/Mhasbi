<?php

namespace App\Tests\Functional;

use App\Entity\Cafe;
use App\Entity\User;
use App\Enum\AccountRole;
use App\Service\Pastrami\Briefing;
use Doctrine\ORM\EntityManagerInterface;
use Symfony\Component\PasswordHasher\Hasher\UserPasswordHasherInterface;

/** Briefing du matin de Pastrami : une fois par jour, selon le rôle, sans clé Claude, désactivable. */
final class BriefingTest extends ApiTestCase
{
    private function em(): EntityManagerInterface
    {
        return static::getContainer()->get(EntityManagerInterface::class);
    }

    private function member(User $owner, AccountRole $role): User
    {
        $user = new User(sprintf('b-%s@example.test', bin2hex(random_bytes(4))), $this->em()->find(Cafe::class, $owner->getCafe()->getId()), $role);
        $user->setPassword(static::getContainer()->get(UserPasswordHasherInterface::class)->hashPassword($user, self::PASSWORD));
        $this->em()->persist($user);
        $this->em()->flush();

        return $user;
    }

    public function testOncePerDayAndKeptInTheConversation(): void
    {
        $owner = $this->createCafe('Café Briefing');
        $this->loginAs($owner);
        $yesterday = (new \DateTimeImmutable('yesterday'))->format('Y-m-d');
        $c = $this->upload('/api/closures', 1, ['register' => 'Matin', 'businessDate' => $yesterday]);
        $this->api('PUT', '/api/closures/'.$c['id'], ['totalCollected' => 90_000, 'lines' => [['label' => 'Expresso', 'quantity' => 30, 'amount' => 90_000]]]);
        $this->api('POST', '/api/closures/'.$c['id'].'/validate');

        $b = $this->api('GET', '/api/pastrami/briefing')['briefing'];
        self::assertResponseIsSuccessful();
        self::assertNotNull($b);
        self::assertMatchesRegularExpression('/^(Sba7 el khir|Ahla w sahla|Mse el khir)/', $b['title']);
        self::assertGreaterThanOrEqual(3, \count($b['lines']));
        self::assertLessThanOrEqual(5, \count($b['lines']));
        self::assertContains('El bera7 bi3t 90,000 DT.', array_column($b['lines'], 'text'));
        self::assertGreaterThanOrEqual(1, \count($b['actions']));
        self::assertLessThanOrEqual(3, \count($b['actions']));
        foreach ($b['actions'] as $a) {
            self::assertSame('open', $a['type']);
        }

        // Une seule fois par jour ; il reste dans la conversation, en tête
        self::assertNull($this->api('GET', '/api/pastrami/briefing')['briefing']);
        $history = $this->api('GET', '/api/pastrami')['history'];
        self::assertSame('assistant', $history[0]['role']);
        self::assertStringContainsString('El bera7 bi3t', $history[0]['text']);
        self::assertSame('briefing', $history[0]['actions'][0]['type']);
    }

    public function testRolesOnlySeeWhatTheyAreAllowedTo(): void
    {
        $owner = $this->createCafe();
        $this->loginAs($owner);
        $this->api('PATCH', '/api/settings', ['managerSeesMoney' => false]);
        $yesterday = (new \DateTimeImmutable('yesterday'))->format('Y-m-d');
        $c = $this->upload('/api/closures', 1, ['register' => 'Matin', 'businessDate' => $yesterday]);
        $this->api('PUT', '/api/closures/'.$c['id'], ['totalCollected' => 50_000, 'lines' => [['label' => 'Thé', 'quantity' => 20, 'amount' => 50_000]]]);
        $this->api('POST', '/api/closures/'.$c['id'].'/validate');

        $this->loginAs($this->member($owner, AccountRole::Employee));
        $b = $this->api("GET", "/api/pastrami/briefing?preview=1")["briefing"];
        $text = implode(' ', array_column($b['lines'], 'text'));
        self::assertStringNotContainsString('DT', $text);
        self::assertNotContains('stock', array_column($b['lines'], 'key'));
        self::assertNotContains('day', array_column($b['actions'], 'screen'));
        self::assertGreaterThanOrEqual(3, \count($b['lines']));
    }

    public function testCanBeTurnedOffOrDelayed(): void
    {
        $owner = $this->createCafe();
        $this->loginAs($owner);
        self::assertSame(['enabled' => false, 'from' => 0], $this->api('PUT', '/api/pastrami/briefing', ['enabled' => false]));
        self::assertNull($this->api('GET', '/api/pastrami/briefing')['briefing']);
        self::assertFalse($this->api('GET', '/api/pastrami')['briefing']['enabled']);

        $this->api('PUT', '/api/pastrami/briefing', ['enabled' => true, 'from' => 9]);
        $user = $this->em()->find(User::class, $owner->getId());
        $cafe = $user->getCafe();
        $briefing = static::getContainer()->get(Briefing::class);
        self::assertNull($briefing->due($user, $cafe, new \DateTimeImmutable('today 08:30')));
        self::assertNotNull($briefing->due($user, $cafe, new \DateTimeImmutable('today 09:05')));
        self::assertNull($briefing->due($user, $cafe, new \DateTimeImmutable('today 15:00')));
    }
}
