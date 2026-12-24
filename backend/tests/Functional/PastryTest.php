<?php

namespace App\Tests\Functional;

use App\Controller\Api\PastryController;
use App\Entity\DailyProduction;

final class PastryTest extends ApiTestCase
{
    private function teaRoom(): void
    {
        $r = $this->api('POST', '/api/register', [
            'name' => 'Salon Démo', 'businessType' => 'tea_room',
            'email' => sprintf('salon-%s@example.test', bin2hex(random_bytes(4))), 'password' => 'un-mot-de-passe-solide',
        ]);
        self::assertResponseStatusCodeSame(201);
        $this->useToken($r['token']);
    }

    public function testTeaRoomCatalogAndSaleByWeight(): void
    {
        $this->teaRoom();
        self::assertSame('Salon de thé, pâtisserie', $this->api('GET', '/api/me')['businessTypeLabel']);
        $articles = array_column($this->api('GET', '/api/articles'), null, 'name');
        self::assertArrayHasKey('Thé aux pignons', $articles);
        $baklawa = $articles['Baklawa (au kilo)'];
        self::assertTrue($baklawa['soldByWeight']);
        $this->api('PATCH', '/api/articles/'.$baklawa['id'], ['salePrice' => 45_000]);
        $this->api('PATCH', '/api/articles/'.$articles['Thé aux pignons']['id'], ['salePrice' => 4_000]);
        $this->api('PATCH', '/api/settings', ['salesMode' => 'register']);

        // Au poids sans grammes : refusé
        $this->api('POST', '/api/till/sell', ['lines' => [['articleId' => $baklawa['id'], 'quantity' => 1]], 'payment' => 'cash']);
        self::assertResponseStatusCodeSame(422);
        // 350 g à 45 DT le kilo = 15,750 DT
        $ticket = $this->api('POST', '/api/till/sell', ['lines' => [['articleId' => $baklawa['id'], 'grams' => 350], ['articleId' => $articles['Thé aux pignons']['id'], 'quantity' => 2]], 'payment' => 'cash']);
        self::assertResponseIsSuccessful();
        self::assertSame(15_750 + 8_000, $ticket['total']);
        self::assertSame('Baklawa (au kilo) · 350 g', $ticket['lines'][0]['label']);
        // La vente du jour compte les grammes : le stock de baklawa baisse de 350 g
        $sale = array_values(array_filter($this->api('GET', '/api/closures'), static fn ($c) => 'Caisse' === $c['register']))[0];
        self::assertSame(350, array_column($sale['lines'], 'quantity', 'label')['Baklawa (au kilo)']);
    }

    public function testProductionUnsoldAndAdviceForTomorrow(): void
    {
        $this->teaRoom();
        $articles = array_column($this->api('GET', '/api/articles'), 'id', 'name');
        $today = new \DateTimeImmutable('today');
        $day = $this->api('PUT', '/api/production', ['date' => $today->format('Y-m-d'), 'lines' => [['articleId' => $articles['Millefeuille'], 'made' => 20]]]);
        self::assertSame([20, null], [$day['items'][0]['made'], $day['items'][0]['unsold']]);
        // Plus d'invendus que de pièces : refusé
        $this->api('PUT', '/api/production', ['date' => $today->format('Y-m-d'), 'lines' => [['articleId' => $articles['Millefeuille'], 'made' => 20, 'unsold' => 25]]]);
        self::assertResponseStatusCodeSame(422);
        $this->api('PATCH', '/api/articles/'.$articles['Millefeuille'], ['salePrice' => 3_500]);
        $day = $this->api('PUT', '/api/production', ['date' => $today->format('Y-m-d'), 'lines' => [['articleId' => $articles['Millefeuille'], 'made' => 20, 'unsold' => 4]]]);
        self::assertSame([16, 14_000], [$day['items'][0]['sold'], $day['unsoldValue']]);

        // Conseil : moyenne vendue les mêmes jours de la semaine ; tout parti = un peu plus
        $next = $this->api('GET', '/api/production?date='.$today->modify('+7 days')->format('Y-m-d'));
        self::assertSame(16, $next['items'][0]['suggested']);
        $article = static::getContainer()->get('doctrine')->getManager()->getRepository(\App\Entity\Article::class)->find($articles['Millefeuille']);
        $rows = [];
        foreach ([7, 14] as $ago) {
            $p = new DailyProduction($article->getCafe(), $article, $today->modify("-$ago days"));
            $p->setMade(30);
            $p->setUnsold(0);
            $rows[] = $p;
        }
        self::assertSame(33, PastryController::advice($rows, $today)['quantity']);
    }

    public function testCakeOrdersWithDepositAndReminder(): void
    {
        $this->teaRoom();
        $tomorrow = (new \DateTimeImmutable('tomorrow'))->format('Y-m-d');
        $cake = $this->api('POST', '/api/cake-orders', ['customerName' => 'Mme Ben Salah', 'phone' => '22 000 000', 'description' => 'Fraisier 10 parts, « Joyeux anniversaire Lina »', 'pickupAt' => $tomorrow.'T17:30', 'price' => 60_000, 'deposit' => 20_000]);
        self::assertResponseStatusCodeSame(201);
        self::assertSame([40_000, 'pending'], [$cake['balance'], $cake['status']]);
        $this->api('POST', '/api/cake-orders', ['customerName' => 'X', 'description' => 'Tarte', 'pickupAt' => $tomorrow.'T10:00', 'price' => 10_000, 'deposit' => 20_000]);
        self::assertResponseStatusCodeSame(422);
        self::assertSame('ready', $this->api('PATCH', '/api/cake-orders/'.$cake['id'], ['status' => 'ready'])['status']);
        self::assertCount(1, $this->api('GET', '/api/cake-orders'));

        $briefing = static::getContainer()->get(\App\Service\Pastrami\Briefing::class);
        $owner = static::getContainer()->get('doctrine')->getManager()->getRepository(\App\Entity\User::class)->findOneBy([], ['id' => 'DESC']);
        $b = $briefing->build($owner, $owner->getCafe(), new \DateTimeImmutable('today'));
        self::assertSame('cakes', $b['lines'][0]['key']);
        self::assertStringContainsString('Mme Ben Salah 17:30', $b['lines'][0]['text']);
    }
}
