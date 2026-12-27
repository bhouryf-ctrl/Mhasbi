<?php

namespace App\Tests\Functional;

use App\Entity\Cafe;
use App\Entity\EveningSummaryLog;
use App\Entity\User;
use App\Enum\AccountRole;
use App\Service\Summary\EveningSender;
use App\Service\Summary\WhatsAppClient;
use Doctrine\ORM\EntityManagerInterface;
use Symfony\Component\PasswordHasher\Hasher\UserPasswordHasherInterface;

/** Résumé du soir : chiffres, langues, réglages, canaux de secours sans WhatsApp, envoi planifié sans doublon. */
final class EveningSummaryTest extends ApiTestCase
{
    private function em(): EntityManagerInterface
    {
        return static::getContainer()->get(EntityManagerInterface::class);
    }

    private function closure(string $register, string $date, int $total, ?int $counted = null): void
    {
        $c = $this->upload('/api/closures', 1, ['register' => $register, 'businessDate' => $date]);
        $this->api('PUT', '/api/closures/'.$c['id'], ['totalCollected' => $total, 'lines' => [['label' => 'Expresso', 'quantity' => 10, 'amount' => $total]]]);
        $this->api('POST', '/api/closures/'.$c['id'].'/validate');
        self::assertResponseIsSuccessful();
        if (null !== $counted) {
            $this->api('POST', '/api/closures/'.$c['id'].'/cash-count', ['countedCash' => $counted]);
        }
    }

    private function member(User $owner, AccountRole $role): User
    {
        $user = new User(sprintf("m-%s@example.test", bin2hex(random_bytes(4))), $this->em()->find(Cafe::class, $owner->getCafe()->getId()), $role);
        $user->setPassword(static::getContainer()->get(UserPasswordHasherInterface::class)->hashPassword($user, self::PASSWORD));
        $this->em()->persist($user);
        $this->em()->flush();

        return $user;
    }

    public function testDigestComparesWithTheSameDayLastWeekAndFlagsAnAbnormalCashGap(): void
    {
        $owner = $this->createCafe('Café Résumé');
        $this->loginAs($owner);
        $this->closure('Matin', '2026-12-07', 100_000);
        $this->closure('Matin', '2026-12-14', 120_000, 110_000);

        $d = $this->api('GET', '/api/evening-summary?date=2026-12-14');
        self::assertFalse($d['locked']);
        $s = $d['summary'];
        self::assertSame(120_000, $s['revenue']);
        self::assertSame(100_000, $s['previous']);
        self::assertSame(20, $s['change']);
        self::assertTrue($s['registers'][0]['abnormal']);
        self::assertTrue($s['alert']);
        self::assertSame('derja', $s['language']);
        self::assertStringContainsString('Bi3a lyoum : 120,000 DT (+20 %', $s['text']);
        self::assertStringContainsString('⚠️', $s['text']);
        self::assertStringContainsString('Ras balek', $s['text']);
        self::assertStringStartsWith('https://wa.me/?text=', $s['share']);

        // Une seule caisse fermée sur deux : pas de pourcentage trompeur
        $this->closure('Soir', '2026-12-07', 50_000);
        $s = $this->api('GET', '/api/evening-summary?date=2026-12-14')['summary'];
        self::assertNull($s['change']);
        self::assertStringContainsString('ma famma ch nqarnou', $s['text']);

        // En français et en arabe ; éléments retirés
        $this->api('PUT', '/api/evening-summary/settings', ['language' => 'fr', 'items' => ['balance' => false]]);
        $s = $this->api('GET', '/api/evening-summary?date=2026-12-14')['summary'];
        self::assertStringContainsString('Ventes du jour : 120,000 DT', $s['text']);
        self::assertStringNotContainsString('Solde de la journée', $s['text']);
        $this->api('PUT', '/api/evening-summary/settings', ['language' => 'ar']);
        self::assertStringContainsString('مبيعات اليوم', $this->api('GET', '/api/evening-summary?date=2026-12-14')['summary']['text']);
    }

    public function testSettingsAreForTheOwnerAndPhonesAreChecked(): void
    {
        $owner = $this->createCafe();
        $this->loginAs($owner);
        $saved = $this->api('PUT', '/api/evening-summary/settings', ['enabled' => true, 'time' => '22:15', 'phones' => ['98 123 456', '+216 98 123 456'], 'onlyAlerts' => true]);
        self::assertResponseIsSuccessful();
        self::assertSame(['21698123456'], $saved['phones']);
        self::assertSame('22:15', $saved['time']);
        self::assertTrue($saved['onlyAlerts']);
        $this->api('PUT', '/api/evening-summary/settings', ['time' => '25:00', 'phones' => ['12']]);
        self::assertResponseStatusCodeSame(422);

        $this->loginAs($this->member($owner, AccountRole::Manager));
        $this->api('GET', '/api/evening-summary');
        self::assertResponseStatusCodeSame(403);
        $this->api('PUT', '/api/evening-summary/settings', ['enabled' => false]);
        self::assertResponseStatusCodeSame(403);
    }

    public function testWithoutWhatsAppTheSummaryStillReachesTheAppAndIsLogged(): void
    {
        $owner = $this->createCafe();
        $this->loginAs($owner);
        $this->api('PUT', '/api/evening-summary/settings', ['enabled' => true, 'phones' => ['98123456']]);
        $preview = $this->api('POST', '/api/evening-summary/preview');
        self::assertResponseIsSuccessful();
        $byChannel = array_column($preview['results'], null, 'channel');
        self::assertSame('skipped', $byChannel['whatsapp']['status']);
        self::assertStringContainsString('pas encore configuré', $byChannel['whatsapp']['detail']);
        self::assertSame('sent', $byChannel['app']['status']);
        self::assertSame('skipped', $byChannel['email']['status']);
        self::assertNotEmpty($preview['text']);
        self::assertSame('preview', $preview['history'][0]['kind']);
        self::assertFalse($this->api('GET', '/api/evening-summary')['whatsappConfigured']);
    }

    public function testTheScheduledSendHappensOnceAtTheChosenTime(): void
    {
        $owner = $this->createCafe('Café Planifié');
        $this->loginAs($owner);
        $this->api('PUT', '/api/evening-summary/settings', ['enabled' => true, 'time' => '21:00', 'phones' => ['98123456']]);
        $sent = [];
        $this->client->disableReboot();
        static::getContainer()->set(WhatsAppClient::class, new class($sent) extends WhatsAppClient {
            public function __construct(private array &$sent)
            {
            }

            public function configured(string $template = 'WHATSAPP_TEMPLATE_RESUME'): bool
            {
                return true;
            }

            public function sendTemplate(string $phone, array $params, string $template = 'WHATSAPP_TEMPLATE_RESUME'): array
            {
                $this->sent[] = [$phone, $params];

                return ['ok' => true, 'detail' => 'Message wamid.test'];
            }
        });
        $sender = static::getContainer()->get(EveningSender::class);
        $mine = static fn (array $done) => array_values(array_filter($done, static fn ($d) => 'Café Planifié' === $d['cafe']));

        self::assertSame([], $mine($sender->sendDue(new \DateTimeImmutable('today 20:59'))));
        self::assertCount(1, $mine($sender->sendDue(new \DateTimeImmutable('today 21:00'))));
        self::assertSame([], $mine($sender->sendDue(new \DateTimeImmutable('today 21:01'))));
        self::assertSame([], $mine($sender->sendDue(new \DateTimeImmutable('today 23:59'))));

        self::assertCount(1, $sent);
        [$phone, $params] = $sent[0];
        self::assertSame('21698123456', $phone);
        self::assertCount(3, $params);
        self::assertStringContainsString('Café Planifié', $params[0]);
        self::assertStringEndsWith('/app/', $params[2]);
        // Chaque variable du modèle tient sur une ligne
        self::assertStringNotContainsString("\n", WhatsAppClient::param($params[1]));

        $cafe = $this->em()->find(Cafe::class, $owner->getCafe()->getId());
        $logs = $this->em()->getRepository(EveningSummaryLog::class)->findBy(['cafe' => $cafe, 'channel' => 'whatsapp']);
        self::assertCount(1, $logs);
        self::assertSame('sent', $logs[0]->getStatus());
        self::assertSame('scheduled', $this->api('GET', '/api/evening-summary')['history'][0]['kind']);
    }

    public function testOnlyAlertsSkipsAQuietDay(): void
    {
        $owner = $this->createCafe('Café Calme');
        $this->loginAs($owner);
        $today = (new \DateTimeImmutable('today'))->format('Y-m-d');
        $this->closure('Matin', $today, 80_000, 80_000);
        $this->api('PUT', '/api/evening-summary/settings', ['enabled' => true, 'phones' => ['98123456'], 'onlyAlerts' => true]);
        $cafe = $this->em()->find(Cafe::class, $owner->getCafe()->getId());
        $results = static::getContainer()->get(EveningSender::class)->send($cafe, new \DateTimeImmutable('today'), EveningSummaryLog::SCHEDULED);
        self::assertSame('skipped', $results[0]['status']);
        self::assertSame('Aucune alerte aujourd\'hui', $results[0]['detail']);
    }

    public function testEssentielShowsTheCardLocked(): void
    {
        $owner = $this->createCafe();
        $cafe = $this->em()->find(Cafe::class, $owner->getCafe()->getId());
        $cafe->setPlan($this->em()->getRepository(\App\Entity\Plan::class)->findOneBy(['code' => 'essentiel']), new \DateTimeImmutable('+30 days'));
        $this->em()->flush();
        $this->loginAs($owner);
        $d = $this->api('GET', '/api/evening-summary');
        self::assertTrue($d['locked']);
        self::assertNull($d['summary']);
        $this->api('POST', '/api/evening-summary/preview');
        self::assertResponseStatusCodeSame(403);
    }
}
