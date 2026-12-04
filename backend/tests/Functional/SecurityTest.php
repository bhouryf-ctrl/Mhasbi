<?php

namespace App\Tests\Functional;

/**
 * Isolation stricte entre cafés et protection de la connexion.
 */
final class SecurityTest extends ApiTestCase
{
    public function testACafeCannotReachAnotherCafesData(): void
    {
        $victim = $this->createCafe('Café A');
        $this->loginAs($victim);
        $invoice = $this->upload('/api/invoices');
        $closure = $this->upload('/api/closures');
        $productId = $this->api('GET', '/api/products')[0]['id'];
        $articleId = $this->api('GET', '/api/articles')[0]['id'];
        $supplierId = $this->api('POST', '/api/suppliers', ['name' => 'Fournisseur A'])['id'];

        $this->loginAs($this->createCafe('Café B'));
        $ownArticleId = $this->api('GET', '/api/articles')[0]['id'];

        $attempts = [
            ['GET', '/api/invoices/'.$invoice['id'], null],
            ['PUT', '/api/invoices/'.$invoice['id'], ['number' => 'X']],
            ['POST', '/api/invoices/'.$invoice['id'].'/validate', null],
            ['GET', '/api/invoices/'.$invoice['id'].'/pages/1', null],
            ['GET', '/api/closures/'.$closure['id'], null],
            ['PUT', '/api/closures/'.$closure['id'], ['register' => '9']],
            ['POST', '/api/closures/'.$closure['id'].'/validate', null],
            ['GET', '/api/closures/'.$closure['id'].'/pages/1', null],
            ['PATCH', '/api/products/'.$productId, ['minThreshold' => 1]],
            ['GET', '/api/stock/'.$productId.'/movements', null],
            ['POST', '/api/stock/'.$productId.'/losses', ['quantity' => 1, 'reason' => 'x']],
            ['PATCH', '/api/articles/'.$articleId, ['salePrice' => 1]],
            ['PATCH', '/api/suppliers/'.$supplierId, ['name' => 'Piraté']],
            // Références croisées : utiliser le produit d'un autre café dans sa propre recette
            ['PATCH', '/api/articles/'.$ownArticleId, ['recipe' => [['productId' => $productId, 'quantity' => 1]]]],
            ['POST', '/api/inventory', ['counts' => [['productId' => $productId, 'counted' => 0]]]],
        ];
        foreach ($attempts as [$method, $uri, $body]) {
            $this->api($method, $uri, $body);
            self::assertResponseStatusCodeSame(404, "$method $uri doit renvoyer 404.");
        }

        // Ni les listes ni les statistiques ne mélangent les cafés
        self::assertSame([], $this->api('GET', '/api/invoices'));
        self::assertSame([], $this->api('GET', '/api/closures'));
        self::assertSame([], $this->api('GET', '/api/suppliers'));
        self::assertNotContains($productId, array_column($this->api('GET', '/api/products'), 'id'));

        // Les données du café A n'ont pas bougé
        $this->loginAs($victim);
        self::assertNull($this->api('GET', '/api/invoices/'.$invoice['id'])['number']);
        self::assertSame('Fournisseur A', $this->api('GET', '/api/suppliers')[0]['name']);
    }

    public function testApiRequiresAValidToken(): void
    {
        $this->api('GET', '/api/stock');
        self::assertResponseStatusCodeSame(401);

        $this->client->request('GET', '/api/stock', server: ['HTTP_AUTHORIZATION' => 'Bearer jeton-invente']);
        self::assertResponseStatusCodeSame(401);
    }

    public function testLoginIsBlockedAfterRepeatedFailures(): void
    {
        $user = $this->createCafe();
        for ($i = 0; $i < 5; ++$i) {
            $response = $this->api('POST', '/api/login', ['email' => $user->getEmail(), 'password' => 'mauvais']);
            self::assertResponseStatusCodeSame(401);
            self::assertSame('E-mail ou mot de passe incorrect.', $response['errors'][0]);
        }

        // Même avec le bon mot de passe, le compte est bloqué un moment
        $response = $this->api('POST', '/api/login', ['email' => $user->getEmail(), 'password' => self::PASSWORD]);
        self::assertResponseStatusCodeSame(401);
        self::assertStringContainsString('Trop de tentatives', $response['errors'][0]);
    }
}
