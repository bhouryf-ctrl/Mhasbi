<?php

namespace App\Tests\Functional;

final class MenuTest extends ApiTestCase
{
    public function testPublicMenuShowsVisibleArticlesWithTheirPrices(): void
    {
        $user = $this->createCafe('Café des Arts');
        $this->loginAs($user);
        $articles = array_column($this->api('GET', '/api/articles'), 'id', 'name');
        $this->api('PATCH', '/api/articles/'.$articles['Expresso'], ['salePrice' => 1_500, 'description' => 'Pur arabica']);
        $this->api('PATCH', '/api/articles/'.$articles['Canette de soda'], ['visibleOnMenu' => false]);
        $menuUrl = $this->api('GET', '/api/me')['menuUrl'];

        $this->logout();
        $crawler = $this->client->request('GET', parse_url($menuUrl, \PHP_URL_PATH));

        self::assertResponseIsSuccessful();
        self::assertSelectorTextContains('h1', 'Café des Arts');
        $text = $crawler->filter('main')->text();
        self::assertStringContainsString('Expresso', $text);
        self::assertStringContainsString('Pur arabica', $text);
        self::assertStringContainsString('1,500 DT', $text);
        self::assertStringContainsString('Boissons chaudes', $text);
        self::assertStringNotContainsString('Canette de soda', $text);
        self::assertStringNotContainsString($user->getEmail(), $this->client->getResponse()->getContent());
    }

    public function testPriceChangesAppearWithoutNewQrCode(): void
    {
        $this->loginAs($this->createCafe());
        $path = parse_url($this->api('GET', '/api/me')['menuUrl'], \PHP_URL_PATH);
        $cappuccino = self::byName($this->api('GET', '/api/articles'), 'Cappuccino');

        $this->api('PATCH', '/api/articles/'.$cappuccino['id'], ['salePrice' => 3_500]);
        self::assertStringContainsString('3,500 DT', $this->client->request('GET', $path)->filter('main')->text());

        $this->api('PATCH', '/api/articles/'.$cappuccino['id'], ['salePrice' => 3_800]);
        self::assertStringContainsString('3,800 DT', $this->client->request('GET', $path)->filter('main')->text());
    }

    public function testMenuInArabic(): void
    {
        $this->loginAs($this->createCafe());
        $path = parse_url($this->api('GET', '/api/me')['menuUrl'], \PHP_URL_PATH);
        $this->logout();

        $french = $this->client->request('GET', $path);
        self::assertSame('fr', $french->filter('html')->attr('lang'));
        self::assertSame($path.'?lang=ar', $french->selectLink('العربية')->attr('href'));

        $arabic = $this->client->request('GET', $path.'?lang=ar');
        self::assertSame(['ar', 'rtl'], [$arabic->filter('html')->attr('lang'), $arabic->filter('html')->attr('dir')]);
        self::assertStringContainsString('د.ت', $arabic->filter('main')->text());
        self::assertStringContainsString('مشروبات ساخنة', $arabic->filter('main')->text());
        self::assertStringNotContainsString('Prix TTC', $arabic->text());
        self::assertSame($path, $arabic->selectLink('Français')->attr('href'));

        // Une langue inconnue ou mal écrite : la page reste en français
        self::assertSame('fr', $this->client->request('GET', $path.'?lang[]=ar')->filter('html')->attr('lang'));
    }

    public function testUnknownMenuIsNotFound(): void
    {
        $this->client->request('GET', '/menu/'.str_repeat('0', 32));
        self::assertResponseStatusCodeSame(404);
    }

    public function testQrCodeIsAPngImage(): void
    {
        $this->loginAs($this->createCafe());
        $this->rawGet('/api/menu/qr');

        self::assertResponseIsSuccessful();
        self::assertResponseHeaderSame('Content-Type', 'image/png');
        self::assertStringStartsWith("\x89PNG", $this->client->getResponse()->getContent());
    }
}
