<?php

namespace App\Tests\Functional;

final class ExpressOrderTest extends ApiTestCase
{
    /** @var array<string, int> */
    private array $articles;

    /** @var array<string, int> */
    private array $products;

    private \App\Entity\User $ownerUser;

    /** Café de 4 tables ; renvoie le chemin public de la table 2 */
    private function setUpCafe(): string
    {
        $this->ownerUser = $this->createCafe('Café des Arts');
        $this->loginAs($this->ownerUser);
        $this->articles = array_column($this->api('GET', '/api/articles'), 'id', 'name');
        $this->products = array_column($this->api('GET', '/api/products'), 'id', 'name');
        $this->api('PATCH', '/api/articles/'.$this->articles['Expresso'], ['salePrice' => 1_500]);
        $this->api('PATCH', '/api/articles/'.$this->articles['Cappuccino'], ['salePrice' => 3_000]);
        $tables = $this->api('PUT', '/api/tables', ['count' => 4, 'taxId' => '1234567/A/M/000']);
        self::assertResponseIsSuccessful();
        self::assertSame(4, $tables['count']);
        self::assertSame(['Table 1', 'Table 2', 'Table 3', 'Table 4'], array_column($tables['tables'], 'name'));

        return parse_url($tables['tables'][1]['url'], \PHP_URL_PATH);
    }

    /** Commande envoyée par le client, sans compte, juste après le scan : renvoie la réponse JSON */
    private function order(string $path, array $lines, ?string $note = null, ?array $position = null, ?string $session = null): array
    {
        $this->logout();
        $session ??= $this->scan($path);
        $this->client->request('POST', $path.'/orders', server: ['CONTENT_TYPE' => 'application/json'], content: json_encode(['lines' => $lines, 'note' => $note, 'session' => $session, 'position' => $position]));

        return json_decode((string) $this->client->getResponse()->getContent(), true) ?? [];
    }

    /** Scan du QR code : la carte donne le jeton de session (heure du scan, signée) */
    private function scan(string $path): string
    {
        $this->client->request('GET', $path);
        self::assertSame(1, preg_match('/const session = "([^"]+)"/', (string) $this->client->getResponse()->getContent(), $m));

        return $m[1];
    }

    public function testCustomerOrdersFromTableThenTeamValidatesAndStockDrops(): void
    {
        $path = $this->setUpCafe();
        $owner = $this->api('GET', '/api/me');
        $milkBefore = self::byName($this->api('GET', '/api/products'), 'Lait')['quantity'];

        // Le client ouvre la carte de sa table
        $this->logout();
        $crawler = $this->client->request('GET', $path);
        self::assertResponseIsSuccessful();
        self::assertSelectorTextContains('header', 'Table 2');
        self::assertStringContainsString('Ajouter', $crawler->filter('main')->text());

        // Le prix envoyé par le client est ignoré : seul compte celui de la carte
        $sent = $this->order($path, [
            ['articleId' => $this->articles['Cappuccino'], 'quantity' => 2, 'price' => 1],
            ['articleId' => $this->articles['Expresso'], 'quantity' => 1],
        ], 'Sans sucre');
        self::assertResponseStatusCodeSame(201);
        self::assertSame(['pending', 7_500, 'Table 2'], [$sent['status'], $sent['total'], $sent['table']]);

        // La commande arrive sur l'écran Commandes, et la table s'allume sur le plan
        $this->loginAs($this->ownerUser);
        $pending = $this->api('GET', '/api/orders?status=pending');
        self::assertCount(1, $pending);
        self::assertSame(['Table 2', 'Sans sucre', 7_500], [$pending[0]['table'], $pending[0]['note'], $pending[0]['total']]);
        self::assertSame([0, 1, 0, 0], array_column($this->api('GET', '/api/tables')['tables'], 'pendingOrders'));

        $validated = $this->api('POST', '/api/orders/'.$pending[0]['id'].'/validate');
        self::assertResponseIsSuccessful();
        self::assertSame(['validated', 1, $owner['displayName']], [$validated['status'], $validated['ticketNumber'], $validated['validatedBy']]);
        self::assertSame(['000001', false, '1234567/A/M/000', 7_500], [$validated['ticket']['number'], $validated['ticket']['fiscal'], $validated['ticket']['taxId'], $validated['ticket']['total']]);

        // Le client voit sa commande acceptée
        $this->logout();
        $this->client->request('GET', $path.'/orders/'.$sent['tracking']);
        self::assertSame('validated', json_decode((string) $this->client->getResponse()->getContent(), true)['status']);

        // La vente compte dans la journée, et le lait des cappuccinos est sorti du stock
        $this->loginAs($this->ownerUser);
        $dashboard = $this->api('GET', '/api/dashboard?from='.date('Y-m-d').'&to='.date('Y-m-d'));
        self::assertSame(7_500, $dashboard['revenue']);
        $milkAfter = self::byName($this->api('GET', '/api/products'), 'Lait')['quantity'];
        self::assertSame(240, $milkBefore - $milkAfter);

        // Ticket imprimable, marqué non fiscal
        $this->rawGet('/api/orders/'.$validated['id'].'/ticket');
        self::assertResponseIsSuccessful();
        $ticket = (string) $this->client->getResponse()->getContent();
        self::assertStringContainsString('Ticket non fiscal', $ticket);
        self::assertStringContainsString('000001', $ticket);
        self::assertStringContainsString('7,500 DT', $ticket);

        self::assertSame('served', $this->api('POST', '/api/orders/'.$validated['id'].'/served')['status']);
    }

    public function testCancelledOrderGivesStockBackAndKeepsItsTicket(): void
    {
        $path = $this->setUpCafe();
        $milkBefore = self::byName($this->api('GET', '/api/products'), 'Lait')['quantity'];
        $this->order($path, [['articleId' => $this->articles['Cappuccino'], 'quantity' => 1]]);
        $this->order($path, [['articleId' => $this->articles['Expresso'], 'quantity' => 1]]);

        $this->loginAs($this->ownerUser);
        [$second, $first] = $this->api('GET', '/api/orders?status=pending');
        $this->api('POST', '/api/orders/'.$first['id'].'/validate');
        $cancelled = $this->api('POST', '/api/orders/'.$first['id'].'/cancel', ['reason' => 'Erreur de table']);
        self::assertSame(['cancelled', 1, true], [$cancelled['status'], $cancelled['ticketNumber'], $cancelled['ticket']['cancelled']]);
        self::assertSame($milkBefore, self::byName($this->api('GET', '/api/products'), 'Lait')['quantity']);
        self::assertSame(0, $this->api('GET', '/api/dashboard?from='.date('Y-m-d').'&to='.date('Y-m-d'))['revenue']);

        // Les numéros de ticket se suivent sans trou : le ticket annulé garde le sien
        self::assertSame(2, $this->api('POST', '/api/orders/'.$second['id'].'/validate')['ticketNumber']);
        $this->rawGet('/api/orders/'.$first['id'].'/ticket');
        self::assertStringContainsString('TICKET D\'ANNULATION', (string) $this->client->getResponse()->getContent());
    }

    public function testTableWithARunningOrderIsNotFreeInReservations(): void
    {
        $path = $this->setUpCafe();
        // Les réservations sont pour les restaurants
        static::getContainer()->get('doctrine')->getManager()->getConnection()->executeStatement("UPDATE cafe SET business_type = 'restaurant'");
        $this->loginAs($this->ownerUser);
        $busy = fn (): array => array_column(array_filter($this->api('GET', '/api/reservations')['tables'], static fn ($t) => $t['busy']), 'name');
        $room = fn (string $at = ''): string => array_column($this->api('GET', '/api/reservations/room'.$at)['tables'], 'state', 'name')['Table 2'];
        self::assertSame([[], 'free'], [$busy(), $room()]);
        $this->order($path, [['articleId' => $this->articles['Expresso'], 'quantity' => 1]]);

        $this->loginAs($this->ownerUser);
        self::assertSame([['Table 2'], 'arrived'], [$busy(), $room()]);
        // Une heure choisie : la commande de maintenant n'en dit rien
        self::assertSame('free', $room('?at='.date('Y-m-d', strtotime('+1 day')).'T20:00'));
        $id = $this->api('GET', '/api/orders?status=pending')[0]['id'];
        $this->api('POST', '/api/orders/'.$id.'/validate');
        self::assertSame(['Table 2'], $busy());
        // Réglée : la table se libère
        $this->api('POST', '/api/orders/'.$id.'/served', ['payment' => 'cash']);
        self::assertResponseIsSuccessful();
        self::assertSame([[], 'free'], [$busy(), $room()]);
    }

    public function testOrdersOfTheDayMakeOneSaleWithCashAndCard(): void
    {
        $path = $this->setUpCafe();
        $this->order($path, [['articleId' => $this->articles['Cappuccino'], 'quantity' => 1]]);
        $this->order($path, [['articleId' => $this->articles['Expresso'], 'quantity' => 2]]);
        $this->order($path, [['articleId' => $this->articles['Expresso'], 'quantity' => 1]]);

        $this->loginAs($this->ownerUser);
        [$third, $second, $first] = $this->api('GET', '/api/orders?status=pending');
        foreach ([$first, $second, $third] as $o) {
            $this->api('POST', '/api/orders/'.$o['id'].'/validate');
        }
        // Les commandes à table ne ferment pas la caisse : pas de fausse baisse des ventes sur 7 jours
        self::assertFalse($this->api('GET', '/api/dashboard')['dayComplete']);
        // Une seule vente du jour, ventes regroupées par article
        $sales = array_values(array_filter($this->api('GET', '/api/closures'), static fn ($c) => 'Commandes à table' === $c['register']));
        self::assertCount(1, $sales);
        self::assertSame(7_500, $sales[0]['totalCollected']);
        $byLabel = array_column($sales[0]['lines'], 'quantity', 'label');
        self::assertSame([1, 3], [$byLabel['Cappuccino'], $byLabel['Expresso']]);

        // Payée par carte : la part carte est mise à jour
        self::assertSame('card', $this->api('POST', '/api/orders/'.$second['id'].'/served', ['payment' => 'card'])['paymentMethod']);
        $sale = $this->api('GET', '/api/closures/'.$sales[0]['id']);
        // Les deux autres sont acceptées mais pas encore réglées : vendues, sans espèces attendues dans le tiroir
        self::assertSame([7_500, 0, 3_000, 4_500], [$sale['totalCollected'], $sale['cashAmount'], $sale['cardAmount'], $sale['openAmount']]);
        self::assertCount(2, $this->api('GET', '/api/orders/open'));
        $this->api('POST', '/api/orders/'.$first['id'].'/served', ['payment' => 'cash']);
        $this->api('POST', '/api/orders/'.$third['id'].'/unpaid', ['reason' => 'Parti sans payer']);
        $sale = $this->api('GET', '/api/closures/'.$sales[0]['id']);
        self::assertSame([7_500, 3_000, 3_000, 1_500], [$sale['totalCollected'], $sale['cashAmount'], $sale['cardAmount'], $sale['openAmount']]);
        self::assertSame([], $this->api('GET', '/api/orders/open'));
        $this->api('POST', '/api/orders/'.$third['id'].'/payment', ['payment' => 'cash']);

        // Annulée : retirée de la vente du jour ; la vente ne se modifie pas à la main
        $this->api('POST', '/api/orders/'.$first['id'].'/cancel', ['reason' => 'Erreur']);
        self::assertSame(4_500, $this->api('GET', '/api/closures/'.$sales[0]['id'])['totalCollected']);
        $this->api('POST', '/api/closures/'.$sales[0]['id'].'/reopen');
        self::assertResponseStatusCodeSame(422);
        $this->api('POST', '/api/orders/'.$second['id'].'/cancel', ['reason' => 'Erreur']);
        $this->api('POST', '/api/orders/'.$third['id'].'/cancel', ['reason' => 'Erreur']);
        $this->api('GET', '/api/closures/'.$sales[0]['id']);
        self::assertResponseStatusCodeSame(404);
    }

    public function testTeamCanLowerAQuantityOrRejectTheOrder(): void
    {
        $path = $this->setUpCafe();
        $this->order($path, [['articleId' => $this->articles['Cappuccino'], 'quantity' => 3], ['articleId' => $this->articles['Expresso'], 'quantity' => 1]]);
        $this->order($path, [['articleId' => $this->articles['Expresso'], 'quantity' => 1]]);

        $this->loginAs($this->ownerUser);
        [$second, $first] = $this->api('GET', '/api/orders?status=pending');
        $cappuccinoLine = $first['lines'][0]['id'];
        $this->api('POST', '/api/orders/'.$first['id'].'/validate', ['lines' => [['id' => $cappuccinoLine, 'quantity' => 5]]]);
        self::assertResponseStatusCodeSame(422);
        $validated = $this->api('POST', '/api/orders/'.$first['id'].'/validate', ['lines' => [['id' => $cappuccinoLine, 'quantity' => 1]]]);
        self::assertSame(4_500, $validated['total']);
        self::assertSame(['Cappuccino : 1 au lieu de 3'], $validated['adjustments']);

        $rejected = $this->api('POST', '/api/orders/'.$second['id'].'/reject', ['reason' => 'Plus d\'expresso ce soir']);
        self::assertSame(['rejected', null], [$rejected['status'], $rejected['ticketNumber']]);
        $this->api('POST', '/api/orders/'.$second['id'].'/validate');
        self::assertResponseStatusCodeSame(422);
    }

    public function testCustomerCannotOrderHiddenArticlesOrUseAnotherCafeArticle(): void
    {
        $path = $this->setUpCafe();
        $this->api('PATCH', '/api/articles/'.$this->articles['Canette de soda'], ['visibleOnMenu' => false]);
        $hidden = $this->articles['Canette de soda'];

        self::assertSame(['Un article n\'est plus disponible : rechargez la carte.'], $this->order($path, [['articleId' => $hidden, 'quantity' => 1]])['errors']);
        self::assertResponseStatusCodeSame(422);
        $this->order($path, []);
        self::assertResponseStatusCodeSame(422);
        $this->order($path, [['articleId' => $this->articles['Expresso'], 'quantity' => 500]]);
        self::assertResponseStatusCodeSame(422);

        // Article d'un autre établissement
        $this->loginAs($this->createCafe('Autre café'));
        $other = array_column($this->api('GET', '/api/articles'), 'id', 'name')['Expresso'];
        $this->order($path, [['articleId' => $other, 'quantity' => 1]]);
        self::assertResponseStatusCodeSame(422);

        // Pas de formulaire : JSON seulement
        $this->client->request('POST', $path.'/orders', ['lines' => []]);
        self::assertResponseStatusCodeSame(415);
    }

    public function testMenuShowsArticlePhotosReducedForPhones(): void
    {
        $path = $this->setUpCafe();
        $id = $this->articles['Expresso'];
        // Grande photo envoyée par le gérant dans « Carte et prix »
        $image = imagecreatetruecolor(1600, 1200);
        imagefill($image, 0, 0, (int) imagecolorallocate($image, 120, 70, 30));
        $file = tempnam(sys_get_temp_dir(), 'photo');
        imagejpeg($image, $file, 95);
        $this->client->request('POST', "/api/articles/$id/photo", [], ['photo' => new \Symfony\Component\HttpFoundation\File\UploadedFile($file, 'expresso.jpg', null, null, true)], $this->authServer());
        self::assertResponseIsSuccessful();

        // La carte de la table montre la photo de l'article
        $this->logout();
        $crawler = $this->client->request('GET', $path);
        $src = $crawler->filter('li[data-id="'.$id.'"] img.photo')->attr('src');
        self::assertStringStartsWith($path.'/articles/'.$id.'/photo?v=', $src);
        // Les autres articles ont une vraie photo d'illustration
        $other = $crawler->filter('li[data-id="'.$this->articles['Cappuccino'].'"] img.photo')->attr('src');
        self::assertSame('/img/menu/cappuccino.webp', $other);

        // Photo publique, réduite pour le téléphone, gardée en cache
        $this->client->request('GET', $src);
        self::assertResponseIsSuccessful();
        $response = $this->client->getResponse();
        self::assertSame('image/jpeg', $response->headers->get('Content-Type'));
        self::assertStringContainsString('public', (string) $response->headers->get('Cache-Control'));
        [$width, $height] = getimagesizefromstring((string) $response->getContent());
        self::assertSame([480, 360], [$width, $height]);

        // Pas de photo, article masqué, mauvais QR code ou article d'un autre café : rien
        $this->client->request('GET', $path.'/articles/'.$this->articles['Cappuccino'].'/photo');
        self::assertResponseStatusCodeSame(404);
        $this->loginAs($this->ownerUser);
        $this->api('PATCH', "/api/articles/$id", ['visibleOnMenu' => false]);
        $this->logout();
        $this->client->request('GET', $src);
        self::assertResponseStatusCodeSame(404);
        $this->client->request('GET', '/menu/t/'.str_repeat('0', 32).'/articles/'.$id.'/photo');
        self::assertResponseStatusCodeSame(404);
        $this->loginAs($this->createCafe('Autre café'));
        $other = array_column($this->api('GET', '/api/articles'), 'id', 'name')['Cappuccino'];
        $this->logout();
        $this->client->request('GET', $path.'/articles/'.$other.'/photo');
        self::assertResponseStatusCodeSame(404);
    }

    public function testOrderOnlyOnSiteOnceTheCafeLocationIsSet(): void
    {
        $path = $this->setUpCafe();
        $line = [['articleId' => $this->articles['Expresso'], 'quantity' => 1]];
        $tables = $this->api('PUT', '/api/tables', ['location' => ['latitude' => 36.8065, 'longitude' => 10.1815]]);
        self::assertSame([['latitude' => 36.8065, 'longitude' => 10.1815], 50], [$tables['location'], $tables['orderRadius']]);
        $page = $this->client->request('GET', $path);
        self::assertStringContainsString('Commande sur place uniquement', $page->filter('#cart')->text());

        // Sans position : refusée ; à 900 m : refusée ; à 25 m (dans la salle) : acceptée
        self::assertStringContainsString('Activez la localisation', $this->order($path, $line)['errors'][0]);
        self::assertResponseStatusCodeSame(422);
        self::assertStringContainsString('hors de l\'établissement', $this->order($path, $line, null, ['latitude' => 36.8130, 'longitude' => 10.1860])['errors'][0]);
        self::assertResponseStatusCodeSame(422);
        $this->order($path, $line, null, ['latitude' => 36.8067, 'longitude' => 10.1816]);
        self::assertResponseStatusCodeSame(201);
        $this->order($path, $line, null, ['latitude' => 120, 'longitude' => 10.1816]);
        self::assertResponseStatusCodeSame(422);

        // Emplacement retiré : la commande se fait de partout
        $this->loginAs($this->ownerUser);
        self::assertNull($this->api('PUT', '/api/tables', ['location' => null])['location']);
        $this->order($path, $line);
        self::assertResponseStatusCodeSame(201);
    }

    public function testOrderMustLeaveWithinFifteenMinutesOfTheScan(): void
    {
        $path = $this->setUpCafe();
        $line = [['articleId' => $this->articles['Expresso'], 'quantity' => 1]];
        $token = basename($path);
        $sign = fn (int $time) => $time.'.'.substr(hash_hmac('sha256', $token.'|'.$time, (string) self::getContainer()->getParameter('kernel.secret')), 0, 32);

        self::assertStringContainsString('rescannez le QR code', $this->order($path, $line, null, null, $sign(time() - 16 * 60))['errors'][0]);
        self::assertResponseStatusCodeSame(422);
        // Jeton rajeuni à la main ou absent : refusé
        $this->order($path, $line, null, null, (time() - 60).'.'.str_repeat('0', 32));
        self::assertResponseStatusCodeSame(422);
        $this->order($path, $line, null, null, '');
        self::assertResponseStatusCodeSame(422);
        $this->order($path, $line, null, null, $sign(time() - 14 * 60));
        self::assertResponseStatusCodeSame(201);
    }

    public function testOrderNotValidatedWithinFifteenMinutesExpires(): void
    {
        $path = $this->setUpCafe();
        $sent = $this->order($path, [['articleId' => $this->articles['Expresso'], 'quantity' => 1]]);
        self::assertResponseStatusCodeSame(201);
        self::getContainer()->get(\Doctrine\ORM\EntityManagerInterface::class)->getConnection()
            ->executeStatement("UPDATE table_order SET created_at = created_at - INTERVAL '16 minutes'");

        // Le client voit sa commande expirée
        $this->client->request('GET', $path.'/orders/'.$sent['tracking']);
        $state = json_decode((string) $this->client->getResponse()->getContent(), true);
        self::assertSame(['expired', 'Expirée'], [$state['status'], $state['statusLabel']]);
        self::assertStringContainsString('appelez le serveur', $state['reason']);

        // L'équipe ne la voit plus à valider, et ne peut plus la valider : rien n'est vendu
        $this->loginAs($this->ownerUser);
        self::assertSame([], $this->api('GET', '/api/orders?status=pending'));
        self::assertSame([0, 0, 0, 0], array_column($this->api('GET', '/api/tables')['tables'], 'pendingOrders'));
        $today = $this->api('GET', '/api/orders');
        self::assertSame('expired', $today[0]['status']);
        $this->api('POST', '/api/orders/'.$today[0]['id'].'/validate');
        self::assertResponseStatusCodeSame(422);
        self::assertNull($this->api('GET', '/api/orders/'.$today[0]['id'])['ticketNumber']);
    }

    public function testExpiredOrderCannotBeValidatedEvenIfStillShownPending(): void
    {
        $path = $this->setUpCafe();
        $this->order($path, [['articleId' => $this->articles['Expresso'], 'quantity' => 1]]);
        $this->loginAs($this->ownerUser);
        $id = $this->api('GET', '/api/orders?status=pending')[0]['id'];
        // L'écran du gérant n'est pas encore rafraîchi quand le délai passe
        self::getContainer()->get(\Doctrine\ORM\EntityManagerInterface::class)->getConnection()
            ->executeStatement("UPDATE table_order SET created_at = created_at - INTERVAL '16 minutes'");
        self::assertStringContainsString('Commande expirée', $this->api('POST', "/api/orders/$id/validate")['errors'][0]);
        self::assertResponseStatusCodeSame(422);
        self::assertSame('expired', $this->api('GET', "/api/orders/$id")['status']);
    }

    public function testRemovedTableOrRegeneratedQrNoLongerTakesOrders(): void
    {
        $path = $this->setUpCafe();
        $this->loginAs($this->ownerUser);
        $tables = $this->api('PUT', '/api/tables', ['count' => 1]);
        self::assertSame(1, $tables['count']);
        $this->order($path, [['articleId' => $this->articles['Expresso'], 'quantity' => 1]], null, null, '');
        self::assertResponseStatusCodeSame(422);

        // La table revient avec le même QR code
        $this->loginAs($this->ownerUser);
        $this->api('PUT', '/api/tables', ['count' => 4]);
        $this->order($path, [['articleId' => $this->articles['Expresso'], 'quantity' => 1]]);
        self::assertResponseStatusCodeSame(201);

        // QR code régénéré : l'ancien ne mène plus nulle part
        $this->loginAs($this->ownerUser);
        $id = $this->api('GET', '/api/tables')['tables'][1]['id'];
        $new = parse_url($this->api('POST', '/api/tables/'.$id.'/regenerate')['tables'][1]['url'], \PHP_URL_PATH);
        self::assertNotSame($path, $new);
        $this->logout();
        $this->client->request('GET', $path);
        self::assertResponseStatusCodeSame(404);
    }

    public function testTooManyPendingOrdersFromOneTable(): void
    {
        $path = $this->setUpCafe();
        for ($i = 0; $i < 5; ++$i) {
            $this->order($path, [['articleId' => $this->articles['Expresso'], 'quantity' => 1]]);
            self::assertResponseStatusCodeSame(201);
        }
        $this->order($path, [['articleId' => $this->articles['Expresso'], 'quantity' => 1]]);
        self::assertResponseStatusCodeSame(422);
    }

    public function testFloorPlanRejectsTwoTablesOnOneCell(): void
    {
        $this->setUpCafe();
        $ids = array_column($this->api('GET', '/api/tables')['tables'], 'id');
        $plan = $this->api('PUT', '/api/tables/layout', ['tables' => [
            ['id' => $ids[0], 'x' => 0, 'y' => 0, 'label' => 'Terrasse 1'],
            ['id' => $ids[1], 'x' => 2, 'y' => 0],
        ]]);
        self::assertResponseIsSuccessful();
        self::assertSame(['Terrasse 1', 0, 0], [$plan['tables'][0]['name'], $plan['tables'][0]['x'], $plan['tables'][0]['y']]);

        $this->api('PUT', '/api/tables/layout', ['tables' => [['id' => $ids[2], 'x' => 2, 'y' => 0]]]);
        self::assertResponseStatusCodeSame(422);
        $this->api('PUT', '/api/tables/layout', ['tables' => [['id' => $ids[2], 'x' => 99, 'y' => 0]]]);
        self::assertResponseStatusCodeSame(422);
    }

    public function testEmployeeHandlesOrdersButCannotCancelOrConfigureTables(): void
    {
        $path = $this->setUpCafe();
        $created = $this->api('POST', '/api/accounts', ['email' => 'sami@example.test', 'name' => 'Sami', 'role' => 'employee']);
        $this->order($path, [['articleId' => $this->articles['Expresso'], 'quantity' => 1]]);

        $this->logout();
        $token = $this->api('POST', '/api/login', ['email' => 'sami@example.test', 'password' => $created['temporaryPassword']])['token'];
        $this->useToken($token);
        $this->api('PATCH', '/api/me', ['currentPassword' => $created['temporaryPassword'], 'newPassword' => $created['temporaryPassword'].'-personnel']);
        self::assertResponseIsSuccessful();

        $this->api('GET', '/api/tables');
        self::assertResponseIsSuccessful();
        $order = $this->api('GET', '/api/orders?status=pending')[0];
        self::assertSame('validated', $this->api('POST', '/api/orders/'.$order['id'].'/validate')['status']);
        $this->api('POST', '/api/orders/'.$order['id'].'/cancel', ['reason' => 'Erreur']);
        self::assertResponseStatusCodeSame(403);
        $this->api('PUT', '/api/tables', ['count' => 10]);
        self::assertResponseStatusCodeSame(403);
    }

    public function testOrdersAreIsolatedBetweenCafes(): void
    {
        $path = $this->setUpCafe();
        $this->order($path, [['articleId' => $this->articles['Expresso'], 'quantity' => 1]]);
        $this->loginAs($this->ownerUser);
        $id = $this->api('GET', '/api/orders?status=pending')[0]['id'];

        $this->loginAs($this->createCafe('Autre café'));
        self::assertSame([], $this->api('GET', '/api/orders?status=pending'));
        $this->api('POST', '/api/orders/'.$id.'/validate');
        self::assertResponseStatusCodeSame(404);
    }

    public function testQrSheetListsEveryTable(): void
    {
        $this->setUpCafe();
        $this->rawGet('/api/tables/qr-sheet');
        self::assertResponseIsSuccessful();
        $html = (string) $this->client->getResponse()->getContent();
        self::assertSame(4, substr_count($html, 'data:image/png;base64,'));
        self::assertStringContainsString('Table 4', $html);
    }

    public function testOneDrawerForTillAndTablesAndNoDoubleOrderOnASlowNetwork(): void
    {
        $this->setUpCafe();
        $this->api('PATCH', '/api/settings', ['salesMode' => 'room']);
        $table = $this->api('GET', '/api/tables')['tables'][0];
        // Double appui sur un réseau lent : la même référence ne fait qu'une commande
        $order = ['tableId' => $table['id'], 'lines' => [['articleId' => $this->articles['Cappuccino'], 'quantity' => 1]], 'clientRef' => 'order-123'];
        $a = $this->api('POST', '/api/orders', $order);
        $b = $this->api('POST', '/api/orders', $order);
        self::assertSame($a['id'], $b['id']);
        $this->api('POST', '/api/orders/'.$a['id'].'/served', ['payment' => 'cash']);
        // Une vente à la caisse dans le même tiroir
        $this->api('POST', '/api/till/sell', ['lines' => [['articleId' => $this->articles['Expresso'], 'quantity' => 2]], 'payment' => 'cash']);
        $closures = array_column($this->api('GET', '/api/closures'), null, 'register');
        // Le tiroir se compte une fois, sur la caisse : il attend aussi les espèces des tables
        $this->api('POST', '/api/closures/'.$closures['Commandes à table']['id'].'/cash-count', ['countedCash' => 3_000]);
        self::assertResponseStatusCodeSame(422);
        $counted = $this->api('POST', '/api/closures/'.$closures['Caisse']['id'].'/cash-count', ['countedCash' => 6_000, 'openingFloat' => 0]);
        self::assertSame([3_000, 0], [$counted['sharedCash'], $counted['cashGap']]);
    }

    public function testWaiterTakesTheOrderAndTheTableBillIsSplit(): void
    {
        $this->setUpCafe();
        // « Salle et caisse » : les tables et la caisse ensemble
        $this->api('PATCH', '/api/settings', ['salesMode' => 'room']);
        self::assertResponseIsSuccessful();
        $me = $this->api('GET', '/api/me');
        self::assertSame([true, true], [$me['features']['express_order'], $me['features']['register']]);

        $table = $this->api('GET', '/api/tables')['tables'][2];
        $first = $this->api('POST', '/api/orders', ['tableId' => $table['id'], 'lines' => [['articleId' => $this->articles['Cappuccino'], 'quantity' => 2]]]);
        self::assertResponseStatusCodeSame(201);
        self::assertSame(['validated', 6_000], [$first['status'], $first['total']]);
        $this->api('POST', '/api/orders', ['tableId' => $table['id'], 'lines' => [['articleId' => $this->articles['Expresso'], 'quantity' => 2]], 'note' => 'Sans sucre']);

        $bill = $this->api('GET', '/api/tables/'.$table['id'].'/bill');
        self::assertSame(9_000, $bill['total']);
        self::assertCount(2, $bill['orders']);
        // Parts qui ne font pas le total : refusé
        $this->api('POST', '/api/tables/'.$table['id'].'/bill', ['payments' => [['method' => 'cash', 'amount' => 4_000]]]);
        self::assertResponseStatusCodeSame(422);
        // Addition partagée en deux : l'un en espèces, l'autre par carte
        $paid = $this->api('POST', '/api/tables/'.$table['id'].'/bill', ['payments' => [['method' => 'cash', 'amount' => 4_500], ['method' => 'card', 'amount' => 4_500]]]);
        self::assertSame([9_000, 0], [$paid['paidTotal'], $paid['total']]);

        $sale = array_values(array_filter($this->api('GET', '/api/closures'), static fn ($c) => 'Commandes à table' === $c['register']))[0];
        self::assertSame([9_000, 4_500, 4_500], [$sale['totalCollected'], $sale['cashAmount'], $sale['cardAmount']]);
        $orders = $this->api('GET', '/api/orders');
        self::assertTrue($orders[0]['paid']);
        self::assertSame('served', $orders[0]['status']);
    }

    public function testOnlineMenuIsOrderedLikeAMeal(): void
    {
        self::assertSame(['Entrées', 'Plats', 'Desserts', 'Boissons', 'Autres'], array_keys(\App\Service\Menu\CourseOrder::sort(['Boissons' => 1, 'Autres' => 1, 'Desserts' => 1, 'Plats' => 1, 'Entrées' => 1])));
        self::assertSame(['Salades', 'Pizzas', 'Glaces', 'Jus'], array_keys(\App\Service\Menu\CourseOrder::sort(['Jus' => 1, 'Glaces' => 1, 'Pizzas' => 1, 'Salades' => 1])));
    }
}
