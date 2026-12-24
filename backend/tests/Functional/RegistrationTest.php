<?php

namespace App\Tests\Functional;

final class RegistrationTest extends ApiTestCase
{
    private function register(array $overrides = []): array
    {
        return $this->api('POST', '/api/register', [
            'name' => 'Épicerie du Centre',
            'businessType' => 'grocery',
            'email' => sprintf('Gerant-%s@Example.test', bin2hex(random_bytes(4))),
            'password' => 'un-mot-de-passe-solide',
            ...$overrides,
        ]);
    }

    public function testTheFirstNameGivenAtSignupGreetsTheOwner(): void
    {
        $this->useToken($this->register(['firstName' => 'Sami'])['token']);
        self::assertSame('Sami', $this->api('GET', '/api/me')['name']);
        $steps = array_column($this->api('GET', '/api/getting-started')['steps'], null, 'key');
        self::assertTrue($steps['name']['done']);
    }

    public function testBusinessTypesArePublic(): void
    {
        $types = $this->api('GET', '/api/business-types');
        self::assertResponseIsSuccessful();
        self::assertSame(['cafe', 'restaurant', 'tea_room', 'bakery', 'grocery', 'shop', 'other'], array_column($types, 'value'));
        self::assertSame('Épicerie, supérette', self::byName($types, 'grocery', 'value')['label']);
    }

    public function testRegistrationCreatesAnEstablishmentWithTheStarterCatalogOfItsActivity(): void
    {
        $result = $this->register();
        self::assertResponseStatusCodeSame(201);
        self::assertSame('Épicerie du Centre', $result['cafe']);

        // Le jeton remis donne directement accès à l'application
        $this->useToken($result['token']);
        $me = $this->api('GET', '/api/me');
        self::assertSame('grocery', $me['businessType']);
        self::assertFalse($me['transformsProducts']);

        // Épicerie : revente en l'état, un article = une unité du produit de même nom
        $articles = $this->api('GET', '/api/articles');
        $water = self::byName($articles, 'Eau minérale 1,5 L');
        self::assertSame('Boissons', $water['category']);
        self::assertCount(1, $water['recipe']);
        self::assertSame(['Eau minérale 1,5 L', 1], [$water['recipe'][0]['product'], $water['recipe'][0]['quantity']]);
        self::assertNotContains('Expresso', array_column($articles, 'name'));

        // Les catégories de charges sont communes à toutes les activités
        self::assertContains('Loyer', array_column($this->api('GET', '/api/expense-categories'), 'name'));
    }

    public function testEachActivityGetsItsOwnCatalog(): void
    {
        $expected = ['cafe' => 'Expresso', 'restaurant' => 'Spaghetti bolognaise', 'bakery' => 'Croissant'];
        foreach ($expected as $type => $article) {
            $this->logout();
            $this->useToken($this->register(['businessType' => $type])['token']);
            self::assertContains($article, array_column($this->api('GET', '/api/articles'), 'name'), $type);
        }

        // Boutique : catalogue vide, le gérant crée ses propres articles
        $this->logout();
        $this->useToken($this->register(['businessType' => 'shop'])['token']);
        self::assertSame([], $this->api('GET', '/api/articles'));
        self::assertSame([], $this->api('GET', '/api/products'));
    }

    public function testInvalidRegistrationListsEveryProblem(): void
    {
        $result = $this->register(['name' => ' ', 'businessType' => 'casino', 'email' => 'pas-une-adresse', 'password' => 'court']);
        self::assertResponseStatusCodeSame(422);
        self::assertCount(4, $result['errors']);
        self::assertContains('Le mot de passe doit faire au moins 12 caractères.', $result['errors']);
    }

    public function testAnEmailCanOnlyBeUsedOnceWhateverItsCase(): void
    {
        $this->register(['email' => 'patron@example.test']);
        self::assertResponseStatusCodeSame(201);

        $result = $this->register(['email' => 'PATRON@example.test']);
        self::assertResponseStatusCodeSame(422);
        self::assertStringContainsString('connectez-vous', $result['errors'][0]);
    }

    public function testRegistrationsAreLimitedPerAddress(): void
    {
        $this->client->disableReboot();
        for ($i = 0; $i < 5; ++$i) {
            $this->register();
            self::assertResponseStatusCodeSame(201);
        }
        $this->register();
        self::assertResponseStatusCodeSame(429);
    }

    public function testExistingAccountsCanStillLogIn(): void
    {
        $user = $this->createCafe();
        $this->loginAs($user);
        self::assertSame('cafe', $this->api('GET', '/api/me')['businessType']);
    }
}
