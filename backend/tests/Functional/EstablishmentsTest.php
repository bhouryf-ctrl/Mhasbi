<?php

namespace App\Tests\Functional;

use App\Entity\ApiToken;
use App\Entity\User;
use Doctrine\ORM\EntityManagerInterface;

/** Un propriétaire, plusieurs établissements : données séparées, un seul mot de passe, ventes réunies. */
final class EstablishmentsTest extends ApiTestCase
{
    private function open(array $body = []): array
    {
        $r = $this->api('POST', '/api/establishments', $body + ['name' => 'Café de la Marsa', 'businessType' => 'cafe']);

        return $r;
    }

    private function sell(int $price): void
    {
        $articles = array_column($this->api('GET', '/api/articles'), 'id', 'name');
        $this->api('PATCH', '/api/articles/'.$articles['Expresso'], ['salePrice' => $price]);
        $this->api('PATCH', '/api/settings', ['salesMode' => 'register']);
        $this->api('POST', '/api/till/sell', ['payment' => 'cash', 'lines' => [['articleId' => $articles['Expresso'], 'quantity' => 1]]]);
        self::assertResponseIsSuccessful();
    }

    public function testTwoPlacesKeepTheirOwnFigures(): void
    {
        $owner = $this->createCafe('Café des Arts');
        $this->loginAs($owner);
        $first = $this->api('GET', '/api/me');
        self::assertCount(1, $first['establishments']);
        $this->sell(1_000);
        $made = $this->open();
        self::assertResponseStatusCodeSame(201);
        $this->useToken($made['token']);
        $me = $this->api('GET', '/api/me');
        self::assertSame(['Café de la Marsa', $owner->getEmail(), 'owner', $made['id']], [$me['cafe'], $me['email'], $me['role'], $me['cafeId']]);
        self::assertTrue($me['subscription']['trial']);
        self::assertNotSame($first['draftKey'], $me['draftKey']);
        self::assertSame(['Café des Arts', 'Café de la Marsa'], array_column($me['establishments'], 'name'));
        $this->sell(2_500);
        $all = $this->api('GET', '/api/establishments');
        self::assertSame([1_000, 2_500], array_column($all['list'], 'today'));
        self::assertSame([false, true], array_column($all['list'], 'current'));
        self::assertSame(['today' => 3_500, 'yesterday' => 0, 'month' => 3_500], $all['total']);
        // Retour au premier : son chiffre, son équipe
        $this->useToken($this->api('POST', '/api/establishments/'.$first['cafeId'].'/enter')['token']);
        self::assertSame('Café des Arts', $this->api('GET', '/api/me')['cafe']);
        self::assertCount(1, $this->api('GET', '/api/accounts'));
    }

    public function testTheCatalogueIsCopiedThenLivesItsOwnLife(): void
    {
        $this->loginAs($this->createCafe('Café des Arts'));
        $from = $this->api('GET', '/api/me')['cafeId'];
        $articles = $this->api('GET', '/api/articles');
        $id = array_column($articles, 'id', 'name');
        $this->api('PATCH', '/api/articles/'.$id['Expresso'], ['salePrice' => 1_200]);
        $em = static::getContainer()->get(EntityManagerInterface::class);
        $menu = $em->getRepository(\App\Entity\Article::class)->find($id['Cappuccino']);
        $menu->setOptions([['name' => 'Avec', 'multiple' => false, 'required' => true, 'choices' => [['name' => 'Expresso', 'price' => 0, 'articleId' => $id['Expresso']]]]]);
        $em->flush();
        $made = $this->open(['copyFrom' => $from]);
        self::assertResponseStatusCodeSame(201);
        $this->useToken($made['token']);
        $copies = $this->api('GET', '/api/articles');
        self::assertCount(\count($articles), $copies);
        $copy = self::byName($copies, 'Expresso');
        self::assertSame(1_200, $copy['salePrice']);
        self::assertNotSame($id['Expresso'], $copy['id']);
        self::assertSame($copy['id'], self::byName($copies, 'Cappuccino')['options'][0]['choices'][0]['articleId']);
        self::assertSame(array_column(self::byName($articles, 'Expresso')['recipe'], 'quantity'), array_column($copy['recipe'], 'quantity'));
        self::assertSame([0], array_values(array_unique(array_column($this->api('GET', '/api/products'), 'quantity'))));
        $this->api('PATCH', '/api/articles/'.$copy['id'], ['salePrice' => 9_000]);
        $this->useToken($this->api('POST', '/api/establishments/'.$from.'/enter')['token']);
        self::assertSame(1_200, self::byName($this->api('GET', '/api/articles'), 'Expresso')['salePrice']);
    }

    public function testOnePasswordForAllAndNoWayInFromOutside(): void
    {
        $owner = $this->createCafe('Café des Arts');
        $this->loginAs($owner);
        $first = $this->api('GET', '/api/me')['cafeId'];
        $made = $this->open();
        $this->open();
        self::assertResponseStatusCodeSame(422);
        $this->open(['name' => 'Boutique', 'businessType' => 'shop', 'copyFrom' => $first]);
        self::assertResponseStatusCodeSame(422);

        // Un inconnu, puis un employé du premier établissement, n'entrent pas
        $employee = $this->api('POST', '/api/accounts', ['email' => 'rim-'.bin2hex(random_bytes(3)).'@example.test', 'name' => 'Rim', 'role' => 'manager']);
        $this->loginAs($this->createCafe('Café voisin'));
        $this->api('POST', '/api/establishments/'.$made['id'].'/enter');
        self::assertResponseStatusCodeSame(404);
        $this->open(['name' => 'Copie', 'copyFrom' => $first]);
        self::assertResponseStatusCodeSame(422);
        // Le refus ci-dessus a fermé le gestionnaire de cette requête
        $em = static::getContainer()->get('doctrine')->resetManager();
        [$token, $plain] = ApiToken::issue($manager = $em->getRepository(User::class)->find($employee['account']['id']));
        $manager->setMustChangePassword(false);
        $em->persist($token);
        $em->flush();
        $this->useToken($plain);
        $this->api('POST', '/api/establishments/'.$made['id'].'/enter');
        self::assertResponseStatusCodeSame(403);
        self::assertSame([], $this->api('GET', '/api/me')['establishments']);

        // L'adresse interne du compte ajouté n'ouvre rien
        $hidden = $em->getConnection()->fetchOne('SELECT email FROM "user" WHERE main_id = ?', [$owner->getId()]);
        $this->logout();
        $this->api('POST', '/api/login', ['email' => $hidden, 'password' => self::PASSWORD]);
        self::assertResponseStatusCodeSame(401);

        // Mot de passe changé depuis le second : c'est celui du compte, et les autres appareils sont déconnectés
        $this->loginAs($owner);
        $elsewhere = $this->api('POST', '/api/establishments/'.$first.'/enter')['token'];
        $this->useToken($made['token']);
        $this->api('PATCH', '/api/me', ['currentPassword' => self::PASSWORD, 'newPassword' => 'violon-tracteur-59']);
        self::assertResponseIsSuccessful();
        $this->api('GET', '/api/me');
        self::assertResponseIsSuccessful();
        $this->useToken($elsewhere);
        $this->api('GET', '/api/me');
        self::assertResponseStatusCodeSame(401);
        $this->logout();
        $this->api('POST', '/api/login', ['email' => $owner->getEmail(), 'password' => 'violon-tracteur-59']);
        self::assertResponseIsSuccessful();
    }
}
