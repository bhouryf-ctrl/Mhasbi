<?php

namespace App\Tests\Functional;

use App\Enum\BusinessType;
use App\Service\Reservations\Reservations;

final class ReservationTest extends ApiTestCase
{
    private function at(string $modify, string $time): string
    {
        return Reservations::now()->modify($modify)->format('Y-m-d').'T'.$time;
    }

    /** Requête publique en JSON, sans compte */
    private function publicPost(string $uri, array $body): array
    {
        $this->logout();
        $this->client->request('POST', $uri, server: ['CONTENT_TYPE' => 'application/json'], content: json_encode($body));

        return json_decode((string) $this->client->getResponse()->getContent(), true) ?? [];
    }

    public function testOnlineRequestThenTeamConfirmsWithTableAndCustomerFollowsIt(): void
    {
        $owner = $this->createCafe('Restaurant La Marsa', type: BusinessType::Restaurant);
        $this->loginAs($owner);
        $this->api('PUT', '/api/tables', ['count' => 3]);
        $book = $this->api('GET', '/api/reservations');
        self::assertResponseIsSuccessful();
        self::assertCount(3, $book['tables']);
        self::assertTrue($book['settings']['online']);
        $path = parse_url((string) $book['onlineUrl'], \PHP_URL_PATH);
        $token = explode('/', $path)[2];

        // La carte en ligne propose de réserver ; le formulaire s'ouvre
        $this->logout();
        $this->client->request('GET', '/menu/'.$token);
        self::assertStringContainsString('Réserver une table', (string) $this->client->getResponse()->getContent());
        $this->client->request('GET', $path);
        self::assertResponseIsSuccessful();
        self::assertStringContainsString('Envoyer la demande', (string) $this->client->getResponse()->getContent());

        // Refus : trop de personnes, heure fermée, téléphone illisible, date passée
        $this->publicPost('/menu/'.$token.'/reservations', ['name' => 'Amel', 'phone' => '20123456', 'partySize' => 40, 'startsAt' => $this->at('+2 days', '20:00')]);
        self::assertResponseStatusCodeSame(422);
        $this->publicPost('/menu/'.$token.'/reservations', ['name' => 'Amel', 'phone' => '20123456', 'partySize' => 4, 'startsAt' => $this->at('+2 days', '08:00')]);
        self::assertResponseStatusCodeSame(422);
        $this->publicPost('/menu/'.$token.'/reservations', ['name' => 'Amel', 'phone' => 'abc', 'partySize' => 4, 'startsAt' => $this->at('+2 days', '20:00')]);
        self::assertResponseStatusCodeSame(422);
        $this->publicPost('/menu/'.$token.'/reservations', ['name' => 'Amel', 'phone' => '20123456', 'partySize' => 4, 'startsAt' => $this->at('-1 day', '20:00')]);
        self::assertResponseStatusCodeSame(422);

        $sent = $this->publicPost('/menu/'.$token.'/reservations', ['name' => 'Amel B.', 'phone' => '20 123 456', 'partySize' => 4, 'startsAt' => $this->at('+2 days', '20:00'), 'note' => 'Anniversaire']);
        self::assertResponseStatusCodeSame(201);
        $this->client->request('GET', $sent['url']);
        self::assertStringContainsString('en attente de confirmation', (string) $this->client->getResponse()->getContent());
        // Le client demande à être prévenu sur son téléphone
        self::assertStringContainsString('Me prévenir quand c\'est confirmé', (string) $this->client->getResponse()->getContent());
        $browser = \App\Service\Push\WebPush::rawPublic(openssl_pkey_new(['curve_name' => 'prime256v1', 'private_key_type' => \OPENSSL_KEYTYPE_EC]));
        $keys = ['p256dh' => \App\Service\Push\WebPush::b64($browser), 'auth' => \App\Service\Push\WebPush::b64(random_bytes(16))];
        $this->publicPost($sent['url'].'/push', ['endpoint' => 'https://evil.example/x', 'keys' => $keys]);
        self::assertResponseStatusCodeSame(422);
        $this->publicPost($sent['url'].'/push', ['endpoint' => 'https://fcm.googleapis.com/fcm/send/client-1', 'keys' => $keys]);
        self::assertResponseStatusCodeSame(201);
        $this->client->request('GET', '/menu/push-sw.js');
        self::assertResponseIsSuccessful();
        self::assertStringContainsString('showNotification', (string) $this->client->getResponse()->getContent());

        // L'équipe voit la demande et la confirme sur la table 2
        $this->loginAs($owner);
        $book = $this->api('GET', '/api/reservations?date='.substr($this->at('+2 days', '20:00'), 0, 10));
        self::assertCount(1, $book['pending']);
        $r = $book['pending'][0];
        self::assertSame(['Amel B.', '20123456', 4, 'pending', 'online', 'Anniversaire'], [$r['name'], $r['phone'], $r['partySize'], $r['status'], $r['source'], $r['note']]);
        self::assertSame(['count' => 1, 'people' => 4], $book['totals']);
        $table2 = $book['tables'][1]['id'];
        $confirmed = $this->api('POST', '/api/reservations/'.$r['id'].'/confirm', ['tableId' => $table2]);
        self::assertSame(['confirmed', 'Table 2'], [$confirmed['status'], $confirmed['table']]);
        $sentPush = static::getContainer()->get(\App\Service\Push\WebPush::class)->sent;
        $last = end($sentPush);
        self::assertSame(['https://fcm.googleapis.com/fcm/send/client-1', 'Réservation confirmée chez Restaurant La Marsa'], [$last['endpoint'], $last['title']]);
        self::assertStringContainsString('4 pers. Table 2.', $last['body']);

        // Le client voit la confirmation et sa table
        $this->logout();
        $this->client->request('GET', $sent['url']);
        $page = (string) $this->client->getResponse()->getContent();
        self::assertStringContainsString('Réservation confirmée', $page);
        self::assertStringContainsString('Table 2', $page);

        // La même table au même moment : refusée ; une heure plus tard que la fin : acceptée
        $this->loginAs($owner);
        $this->api('POST', '/api/reservations', ['name' => 'Karim', 'phone' => '98765432', 'partySize' => 2, 'startsAt' => $this->at('+2 days', '20:30'), 'tableId' => $table2]);
        self::assertResponseStatusCodeSame(422);
        $other = $this->api('POST', '/api/reservations', ['name' => 'Karim', 'phone' => '98765432', 'partySize' => 2, 'startsAt' => $this->at('+2 days', '21:30'), 'tableId' => $table2]);
        self::assertResponseStatusCodeSame(201);
        self::assertSame('confirmed', $other['status']);

        // Le client annule depuis son lien : la table se libère
        $this->publicPost($sent['url'].'/cancel', []);
        self::assertResponseIsSuccessful();
        $this->loginAs($owner);
        $moved = $this->api('PUT', '/api/reservations/'.$other['id'], ['name' => 'Karim', 'phone' => '98765432', 'partySize' => 3, 'startsAt' => $this->at('+2 days', '20:00'), 'tableId' => $table2]);
        self::assertResponseIsSuccessful();
        self::assertSame(3, $moved['partySize']);

        // « Arrivé » se note le jour même, pas deux jours avant
        $this->api('POST', '/api/reservations/'.$other['id'].'/arrived');
        self::assertResponseStatusCodeSame(422);
        $moved = $this->api('PUT', '/api/reservations/'.$other['id'], ['name' => 'Karim', 'phone' => '98765432', 'partySize' => 3, 'startsAt' => Reservations::now()->modify('+10 minutes')->format('Y-m-d\TH:i'), 'tableId' => $table2]);
        // Arrivée, puis plus rien à faire dessus
        self::assertSame('arrived', $this->api('POST', '/api/reservations/'.$other['id'].'/arrived')['status']);
        $this->api('POST', '/api/reservations/'.$other['id'].'/refuse');
        self::assertResponseStatusCodeSame(422);

        // Réglages : réservation en ligne fermée → le formulaire public disparaît
        $this->api('PUT', '/api/reservations/settings', ['online' => false, 'openFrom' => '18:00', 'openTo' => '01:00']);
        self::assertResponseIsSuccessful();
        $this->api('PUT', '/api/reservations/settings', ['openFrom' => '25:00']);
        self::assertResponseStatusCodeSame(422);
        $this->logout();
        $this->client->request('GET', $path);
        self::assertResponseStatusCodeSame(404);
    }

    public function testQrCodeLetsInOnePersonPerScanUpToTheSeatsBooked(): void
    {
        $owner = $this->createCafe('Resto du Groupe', type: BusinessType::Restaurant);
        $this->loginAs($owner);
        $now = Reservations::now();
        $r = $this->api('POST', '/api/reservations', ['name' => 'Yassine', 'phone' => '22111222', 'partySize' => 6, 'startsAt' => $now->modify('+5 minutes')->format('Y-m-d\TH:i')]);
        self::assertResponseStatusCodeSame(201);
        self::assertStringContainsString('valable pour 6 personnes', $r['message']);
        $code = rawurlencode($r['ticketUrl']);

        // Le client arrive avec 3 personnes : l'employé de l'accueil scanne 1 fois pour lui, puis 2 d'un coup
        $created = $this->api('POST', '/api/accounts', ['email' => 'accueil@example.test', 'name' => 'Accueil', 'role' => 'employee']);
        $this->logout();
        $this->useToken($this->api('POST', '/api/login', ['email' => 'accueil@example.test', 'password' => $created['temporaryPassword']])['token']);
        $this->api('PATCH', '/api/me', ['currentPassword' => $created['temporaryPassword'], 'newPassword' => $created['temporaryPassword'].'-perso']);
        self::assertSame([1, 5, 'arrived'], [($a = $this->api('POST', '/api/reservations/'.$r['id'].'/admit'))['arrivedGuests'], $a['remainingGuests'], $a['status']]);
        $this->loginAs($owner);
        self::assertSame(3, $this->api('POST', '/api/reservations/'.$r['id'].'/admit', ['count' => 2])['arrivedGuests']);
        $scan = $this->api('GET', '/api/reservations/check-in?code='.$code);
        self::assertSame([true, 'Déjà 3 personne(s) entrée(s) sur 6 : il reste 3 place(s).'], [$scan['canArrive'], $scan['warnings'][0]]);

        // Les invités arrivent plus tard avec le QR code transféré
        $this->api('POST', '/api/reservations/'.$r['id'].'/admit', ['count' => 4]);
        self::assertResponseStatusCodeSame(422);
        self::assertSame(6, $this->api('POST', '/api/reservations/'.$r['id'].'/admit', ['count' => 3])['arrivedGuests']);

        // Au-delà des 6 places : refusé
        $full = $this->api('POST', '/api/reservations/'.$r['id'].'/admit');
        self::assertResponseStatusCodeSame(422);
        self::assertStringContainsString('Complet', json_encode($full, \JSON_UNESCAPED_UNICODE));
        self::assertFalse($this->api('GET', '/api/reservations/check-in?code='.$code)['canArrive']);
    }

    public function testTodayHeldTableAndEmployeeRights(): void
    {
        $owner = $this->createCafe('Resto du Port', type: BusinessType::Restaurant);
        $this->loginAs($owner);
        $this->api('PUT', '/api/tables', ['count' => 2]);
        $tables = $this->api('GET', '/api/reservations')['tables'];
        $now = Reservations::now();
        $r = $this->api('POST', '/api/reservations', ['name' => 'Salma', 'phone' => '+21622333444', 'partySize' => 2, 'startsAt' => $now->modify('+10 minutes')->format('Y-m-d\TH:i'), 'tableId' => $tables[0]['id']]);
        self::assertResponseStatusCodeSame(201);
        // Table gardée sur le carnet (bientôt l'heure)
        $book = $this->api('GET', '/api/reservations?date='.$now->modify('+10 minutes')->format('Y-m-d'));
        self::assertSame('Salma', $book['tables'][0]['heldBy']);
        self::assertNull($book['tables'][1]['heldBy']);
        // Le plan de salle des commandes montre la table réservée
        $plan = $this->api('GET', '/api/tables')['tables'];
        self::assertSame(['Salma', true], [$plan[0]['reservation']['name'], $plan[0]['reservation']['now']]);
        self::assertNull($plan[1]['reservation']);

        $created = $this->api('POST', '/api/accounts', ['email' => 'serveur@example.test', 'name' => 'Ali', 'role' => 'employee']);
        $this->logout();
        $token = $this->api('POST', '/api/login', ['email' => 'serveur@example.test', 'password' => $created['temporaryPassword']])['token'];
        $this->useToken($token);
        $this->api('PATCH', '/api/me', ['currentPassword' => $created['temporaryPassword'], 'newPassword' => $created['temporaryPassword'].'-perso']);
        $this->api('GET', '/api/reservations');
        self::assertResponseIsSuccessful();
        $this->api('POST', '/api/reservations/'.$r['id'].'/cancel');
        self::assertResponseStatusCodeSame(403);
        $this->api('POST', '/api/reservations', ['name' => 'X', 'phone' => '22333444', 'partySize' => 2, 'startsAt' => $now->format('Y-m-d\TH:i')]);
        self::assertResponseStatusCodeSame(403);
        // Arrivée : le serveur scanne le QR code du client (lien de suivi) ou tape le code d'arrivée
        self::assertStringContainsString('montrez ce QR code', $r['message']);
        self::assertSame('21622333444', $r['whatsappPhone']);
        self::assertMatchesRegularExpression('/^[0-9A-F]{4} [0-9A-F]{4}$/', $r['code']);
        $scan = $this->api('GET', '/api/reservations/check-in?code='.rawurlencode($r['ticketUrl']));
        self::assertSame(['Salma', $tables[0]['name'], true, []], [$scan['reservation']['name'], $scan['reservation']['table'], $scan['canArrive'], $scan['warnings']]);
        self::assertSame($r['id'], $this->api('GET', '/api/reservations/check-in?code='.rawurlencode(strtolower($r['code'])))['reservation']['id']);
        $this->api('GET', '/api/reservations/check-in?code=ZZZZ');
        self::assertResponseStatusCodeSame(422);
        $arrived = $this->api('POST', '/api/reservations/'.$r['id'].'/arrived');
        // L'arrivée garde le nom de la personne qui avait confirmé
        self::assertSame(['arrived', $r['handledBy']], [$arrived['status'], $arrived['handledBy']]);
        $again = $this->api('GET', '/api/reservations/check-in?code='.rawurlencode($r['ticketUrl']));
        self::assertSame([false, ['Complet : les 2 personnes de cette réservation sont déjà entrées. Personne d\'autre ne peut entrer avec ce QR code.']], [$again['canArrive'], $again['warnings']]);

        // Client reparti : la table est libérée tout de suite
        self::assertSame('left', $this->api('POST', '/api/reservations/'.$r['id'].'/left')['status']);
        self::assertNull($this->api('GET', '/api/reservations')['tables'][0]['heldBy']);

        // La page du client montre le QR code tant que la réservation est à venir
        $this->logout();
        $this->client->request('GET', parse_url($r['ticketUrl'], \PHP_URL_PATH));
        self::assertResponseIsSuccessful();
        self::assertStringNotContainsString('data:image/png', (string) $this->client->getResponse()->getContent());

        // Autre établissement : rien n'est visible
        $other = $this->createCafe('Autre', 'autre@example.test', type: BusinessType::Restaurant);
        $this->loginAs($other);
        $this->api('POST', '/api/reservations/'.$r['id'].'/cancel');
        self::assertResponseStatusCodeSame(404);
    }

    public function testForgottenRequestExpiresAndSameNumberIsRecognised(): void
    {
        $owner = $this->createCafe('Resto de nuit', type: BusinessType::Restaurant);
        $this->loginAs($owner);
        $em = static::getContainer()->get(\Doctrine\ORM\EntityManagerInterface::class);
        $cafe = $em->find(\App\Entity\Cafe::class, $owner->getCafe()->getId());
        $when = Reservations::now()->modify('-3 hours');
        $old = new \App\Entity\Reservation($cafe, 'Oublié', '+21620123456', 2, $when, 90, null, 'online');
        $em->persist($old);
        $em->flush();

        $book = $this->api('GET', '/api/reservations?date='.$when->format('Y-m-d'));
        self::assertSame([], $book['pending']);
        $view = self::byName($book['reservations'], 'Oublié');
        self::assertSame(['refused', 'Demande non confirmée à temps.'], [$view['status'], $view['reason']]);
        self::assertSame(0, $book['totals']['count']);

        $created = $this->api('POST', '/api/reservations', ['name' => 'Rim', 'phone' => '+216 20 123 456', 'partySize' => 2, 'startsAt' => Reservations::now()->modify('+1 day')->format('Y-m-d\T20:00')]);
        self::assertSame('20123456', $created['phone']);
    }

    public function testSeatsCoversRemindersAndCustomerRecord(): void
    {
        $owner = $this->createCafe('Resto des Pins', type: BusinessType::Restaurant);
        $this->loginAs($owner);
        $this->api('PUT', '/api/tables', ['count' => 2]);
        $book = $this->api('GET', '/api/reservations');
        [$t1, $t2] = $book['tables'];
        $token = explode('/', (string) parse_url((string) $book['onlineUrl'], \PHP_URL_PATH))[2];

        // Places de la table : 4 personnes sur une table de 2 refusées
        $this->api('PUT', '/api/tables/layout', ['tables' => [['id' => $t1['id'], 'x' => null, 'y' => null, 'seats' => 2]]]);
        self::assertSame(2, $this->api('GET', '/api/reservations')['tables'][0]['seats']);
        $err = $this->api('POST', '/api/reservations', ['name' => 'Groupe', 'phone' => '22111222', 'partySize' => 4, 'startsAt' => $this->at('+1 day', '20:00'), 'tableId' => $t1['id']]);
        self::assertResponseStatusCodeSame(422);
        self::assertStringContainsString('2 places pour 4 personnes', json_encode($err, \JSON_UNESCAPED_UNICODE));
        $this->api('POST', '/api/reservations', ['name' => 'Groupe', 'phone' => '22111222', 'partySize' => 4, 'startsAt' => $this->at('+1 day', '20:00'), 'tableId' => $t2['id']]);
        self::assertResponseStatusCodeSame(201);

        // Couverts au plus en même temps (en ligne) : 6 ; 4 déjà réservés à 20:00
        $this->api('PUT', '/api/reservations/settings', ['maxCovers' => 6]);
        $this->logout();
        $this->client->request('GET', '/menu/'.$token.'/reservations/full?date='.substr($this->at('+1 day', '20:00'), 0, 10).'&size=4');
        $full = json_decode((string) $this->client->getResponse()->getContent(), true)['full'];
        self::assertContains('20:00', $full);
        self::assertNotContains('12:00', $full);
        $this->publicPost('/menu/'.$token.'/reservations', ['name' => 'Nour', 'phone' => '55666777', 'partySize' => 4, 'startsAt' => $this->at('+1 day', '20:00')]);
        self::assertResponseStatusCodeSame(422);
        $this->publicPost('/menu/'.$token.'/reservations', ['name' => 'Nour', 'phone' => '55666777', 'partySize' => 2, 'startsAt' => $this->at('+1 day', '20:00')]);
        self::assertResponseStatusCodeSame(201);

        // Rappel : réservation confirmée dans 2 heures, à envoyer ; le client confirme depuis sa page
        $this->loginAs($owner);
        $soon = $this->api('POST', '/api/reservations', ['name' => 'Walid', 'phone' => '98000111', 'partySize' => 2, 'startsAt' => Reservations::now()->modify('+2 hours')->format('Y-m-d\TH:i')]);
        self::assertStringContainsString('confirmer votre venue', $soon['reminderMessage']);
        self::assertSame([$soon['id']], array_column($this->api('GET', '/api/reservations')['reminders'], 'id'));
        $this->api('POST', '/api/reservations/'.$soon['id'].'/reminded');
        self::assertSame([], $this->api('GET', '/api/reservations')['reminders']);
        $this->publicPost(parse_url($soon['ticketUrl'], \PHP_URL_PATH).'/confirm', []);
        self::assertResponseIsSuccessful();
        $this->client->request('GET', parse_url($soon['ticketUrl'], \PHP_URL_PATH));
        self::assertStringContainsString('Vous avez confirmé votre venue', (string) $this->client->getResponse()->getContent());

        // Fiche client : deux « pas venu » au même numéro → client à risque ; message de refus prêt à envoyer
        $this->loginAs($owner);
        foreach (['-10 days', '-3 days'] as $when) {
            $r = $this->api('POST', '/api/reservations', ['name' => 'Walid', 'phone' => '+216 98 000 111', 'partySize' => 2, 'startsAt' => $this->at('+1 day', '13:00')]);
            $em = static::getContainer()->get(\Doctrine\ORM\EntityManagerInterface::class);
            $entity = $em->find(\App\Entity\Reservation::class, $r['id']);
            $entity->update('Walid', '98000111', 2, Reservations::now()->modify($when), 90, null);
            $entity->setStatus(\App\Entity\Reservation::NO_SHOW, null);
            $em->flush();
        }
        $record = $this->api('GET', '/api/reservations/customer?phone=98000111');
        self::assertSame([0, 2, 'risk'], [$record['visits'], $record['noShows'], $record['tag']]);
        self::assertCount(3, $record['reservations']);
        $view = self::byName($this->api('GET', '/api/reservations')['reminders'] ?: $record['reservations'], 'Walid');
        self::assertSame('risk', $view['customer']['tag']);
        $refused = $this->api('POST', '/api/reservations/'.$soon['id'].'/cancel', ['reason' => 'Fermeture exceptionnelle']);
        self::assertStringContainsString('Fermeture exceptionnelle', $refused['refusalMessage']);

        // Plan de salle des commandes : la table 2 est réservée demain soir, pas encore ce soir
        $tables = $this->api('GET', '/api/tables')['tables'];
        self::assertSame(2, $tables[0]['seats']);
    }

    public function testAllReceivedReservationsAndStatistics(): void
    {
        $owner = $this->createCafe('Resto Stats', type: BusinessType::Restaurant);
        $this->loginAs($owner);
        $now = Reservations::now();
        $today = $this->api('POST', '/api/reservations', ['name' => 'Salma', 'phone' => '22333444', 'partySize' => 2, 'startsAt' => $now->modify('+10 minutes')->format('Y-m-d\TH:i')]);
        $this->api('POST', '/api/reservations', ['name' => 'Karim', 'phone' => '22555666', 'partySize' => 6, 'startsAt' => $this->at('+2 days', '20:00')]);
        $gone = $this->api('POST', '/api/reservations', ['name' => 'Nour', 'phone' => '22777888', 'partySize' => 3, 'startsAt' => $this->at('+3 days', '13:00')]);
        $this->api('POST', '/api/reservations/'.$gone['id'].'/cancel');

        $all = $this->api('GET', '/api/reservations/all');
        self::assertResponseIsSuccessful();
        self::assertSame(['Nour', 'Karim', 'Salma'], array_column($all['reservations'], 'name'));
        self::assertSame(['Karim'], array_column($this->api('GET', '/api/reservations/all?q=kar')['reservations'], 'name'));
        self::assertSame(['Nour'], array_column($this->api('GET', '/api/reservations/all?status=cancelled')['reservations'], 'name'));

        $this->api('POST', '/api/reservations/'.$today['id'].'/arrived');
        $stats = $this->api('GET', '/api/reservations/stats?days=7');
        self::assertResponseIsSuccessful();
        self::assertSame(1, $stats['total']);
        self::assertSame(2, $stats['people']);
        self::assertSame(0, $stats['noShowRate']);
        self::assertCount(7, $stats['perDay']);
        self::assertSame(['count' => 1, 'people' => 6], $stats['next7Days']);
    }

    public function testClosedDaysRamadanHoursCapacityWarningAndOldDataErased(): void
    {
        $owner = $this->createCafe('Resto du Lac', type: BusinessType::Restaurant);
        $this->loginAs($owner);
        $this->api('PUT', '/api/tables', ['count' => 2]);
        $book = $this->api('GET', '/api/reservations');
        $token = explode('/', (string) parse_url((string) $book['onlineUrl'], \PHP_URL_PATH))[2];
        $in3 = Reservations::now()->modify('+3 days');
        $in4 = Reservations::now()->modify('+4 days');

        // Jour de fermeture et date fermée : refusés en ligne, grisés dans le formulaire
        $this->api('PUT', '/api/reservations/settings', ['closedWeekdays' => [(int) $in3->format('N')], 'closedDates' => [$in4->format('Y-m-d'), '2020-01-01'], 'maxCovers' => 4]);
        self::assertResponseIsSuccessful();
        $settings = $this->api('GET', '/api/reservations')['settings'];
        self::assertSame([$in4->format('Y-m-d')], $settings['closedDates']);
        $this->publicPost('/menu/'.$token.'/reservations', ['name' => 'Amel', 'phone' => '20123456', 'partySize' => 2, 'startsAt' => $in3->format('Y-m-d').'T20:00']);
        self::assertResponseStatusCodeSame(422);
        self::assertStringContainsString('fermé', (string) json_encode(json_decode((string) $this->client->getResponse()->getContent(), true), \JSON_UNESCAPED_UNICODE));
        $this->publicPost('/menu/'.$token.'/reservations', ['name' => 'Amel', 'phone' => '20123456', 'partySize' => 2, 'startsAt' => $in4->format('Y-m-d').'T20:00']);
        self::assertResponseStatusCodeSame(422);
        $this->client->request('GET', '/menu/'.$token.'/reservations/full?date='.$in4->format('Y-m-d').'&size=2');
        self::assertTrue(json_decode((string) $this->client->getResponse()->getContent(), true)['closed']);
        $this->loginAs($owner);
        $this->api('PUT', '/api/reservations/settings', ['closedWeekdays' => [1, 2, 3, 4, 5, 6, 7]]);
        self::assertResponseStatusCodeSame(422);

        // Champ piège rempli par un robot : rien n'est enregistré
        $this->loginAs($owner);
        $this->api('PUT', '/api/reservations/settings', ['closedWeekdays' => [], 'closedDates' => []]);
        $this->publicPost('/menu/'.$token.'/reservations', ['name' => 'Robot', 'phone' => '20999888', 'partySize' => 2, 'startsAt' => $in3->format('Y-m-d').'T20:00', 'website' => 'http://spam']);
        self::assertResponseStatusCodeSame(422);

        // Heures du Ramadan : elles remplacent les heures habituelles pendant le mois
        $ramadan = \App\Service\Analytics\TunisianCalendar::RAMADAN[2027];
        $cafe = static::getContainer()->get(\Doctrine\ORM\EntityManagerInterface::class)->getRepository(\App\Entity\Cafe::class)->find($owner->getCafe()->getId());
        $cafe->setReservationSettings(['ramadanFrom' => '20:00', 'ramadanTo' => '02:00']);
        self::assertSame(['20:00', '02:00'], Reservations::hoursFor($cafe, new \DateTimeImmutable($ramadan[0].' +3 days')));
        self::assertSame(['12:00', '23:00'], Reservations::hoursFor($cafe, new \DateTimeImmutable($ramadan[1].' +3 days')));

        // L'équipe dépasse la capacité : prévenue, pas bloquée
        $this->loginAs($owner);
        $this->api('POST', '/api/reservations', ['name' => 'Groupe', 'phone' => '22111222', 'partySize' => 3, 'startsAt' => $in3->format('Y-m-d').'T20:00']);
        $second = $this->api('POST', '/api/reservations', ['name' => 'Deux', 'phone' => '22111333', 'partySize' => 2, 'startsAt' => $in3->format('Y-m-d').'T20:30']);
        self::assertResponseStatusCodeSame(201);
        self::assertSame('Attention : 5 couverts sur 4 à 20:30.', $second['warning']);

        // Plus de 12 mois : nom et numéro effacés
        $old = static::getContainer()->get(\Doctrine\ORM\EntityManagerInterface::class)->getRepository(\App\Entity\Reservation::class)->find($second['id']);
        $old->update('Deux', '22111333', 2, Reservations::now()->modify('-13 months'), 90, 'Fenêtre');
        static::getContainer()->get(\Doctrine\ORM\EntityManagerInterface::class)->flush();
        $this->api('GET', '/api/reservations');
        static::getContainer()->get(\Doctrine\ORM\EntityManagerInterface::class)->clear();
        $old = static::getContainer()->get(\Doctrine\ORM\EntityManagerInterface::class)->getRepository(\App\Entity\Reservation::class)->find($second['id']);
        self::assertSame(['Client', ''], [$old->getCustomerName(), $old->getPhone()]);
        self::assertNull($old->getNote());
    }

    /** Soirée réelle : un groupe sur deux tables réunies, modifié plusieurs fois, vu par les serveurs */
    public function testJoinedTablesSurviveEditsAndShowOnTheFloorPlan(): void
    {
        $owner = $this->createCafe('Resto Tables Réunies', type: BusinessType::Restaurant);
        $this->loginAs($owner);
        $this->api('PUT', '/api/tables', ['count' => 5]);
        $tables = $this->api('GET', '/api/reservations')['tables'];
        [$t1, $t2, $t3, $t4, $t5] = array_column($tables, 'id');
        $this->api('PUT', '/api/tables/layout', ['tables' => array_map(static fn ($id, $x) => ['id' => $id, 'x' => $x, 'y' => 0, 'seats' => 4], [$t1, $t2, $t3, $t4, $t5], range(0, 4))]);
        self::assertResponseIsSuccessful();
        // Dans dix minutes : les tables doivent rester libres dès maintenant
        $soon = Reservations::now()->modify('+10 minutes')->format('Y-m-d\TH:i');
        $body = ['name' => 'Famille Trabelsi', 'phone' => '22333444', 'partySize' => 8, 'startsAt' => $soon, 'durationMinutes' => 90];
        $r = $this->api('POST', '/api/reservations', $body);
        $url = '/api/reservations/'.$r['id'];
        $this->api('POST', $url.'/table', ['tableIds' => [$t2, $t1]]);
        self::assertResponseIsSuccessful();

        // Plan des serveurs : les deux tables sont réservées, la troisième est libre
        $plan = fn (): array => array_column($this->api('GET', '/api/tables')['tables'], 'reservation', 'id');
        $seen = $plan();
        foreach ([$t1, $t2] as $id) {
            self::assertSame(['Famille Trabelsi', 8, true], [$seen[$id]['name'], $seen[$id]['partySize'], $seen[$id]['now']]);
        }
        self::assertNull($seen[$t3]);

        // Seule la remarque change (l'application n'envoie que la table principale) : rien n'est libéré
        $edited = $this->api('PUT', $url, ['note' => 'Anniversaire', 'tableId' => $t2] + $body);
        self::assertResponseIsSuccessful();
        self::assertSame(['Anniversaire', [$t2, $t1]], [$edited['note'], $edited['tableIds']]);
        $this->api('POST', '/api/reservations', ['name' => 'Passage', 'phone' => '22555666', 'partySize' => 2, 'startsAt' => $soon, 'tableId' => $t1]);
        self::assertResponseStatusCodeSame(422);

        // Le groupe grandit au-delà des places réunies : refusé, et rien n'a bougé
        $this->api('PUT', $url, ['partySize' => 10, 'tableId' => $t2] + $body);
        self::assertResponseStatusCodeSame(422);
        $still = $plan();
        self::assertSame([8, 8], [$still[$t1]['partySize'], $still[$t2]['partySize']]);

        // Nouvelle heure où la table 1 est déjà prise : refusé, les deux tables restent à l'heure d'origine
        $later = Reservations::now()->modify('+4 hours')->format('Y-m-d\TH:i');
        $this->api('POST', '/api/reservations', ['name' => 'Karim', 'phone' => '98765432', 'partySize' => 2, 'startsAt' => $later, 'tableId' => $t1]);
        self::assertResponseStatusCodeSame(201);
        $refused = $this->api('PUT', $url, ['startsAt' => $later, 'tableId' => $t2] + $body);
        self::assertResponseStatusCodeSame(422);
        self::assertStringContainsString('Table 1 est déjà réservée', json_encode($refused, \JSON_UNESCAPED_UNICODE));
        self::assertSame('Famille Trabelsi', $plan()[$t1]['name']);

        // La même table envoyée deux fois ne compte pas deux fois ses places
        $this->api('POST', $url.'/table', ['tableIds' => [$t3, $t3]]);
        self::assertResponseStatusCodeSame(422);

        // Autre table principale choisie : les anciennes tables se libèrent
        $moved = $this->api('PUT', $url, ['partySize' => 4, 'tableId' => $t3] + $body);
        self::assertResponseIsSuccessful();
        self::assertSame([$t3], $moved['tableIds']);
        $seen = $plan();
        self::assertSame([null, 'Famille Trabelsi'], [$seen[$t2], $seen[$t3]['name']]);

        // Réunies de nouveau, puis client parti : les deux tables sont libres
        $this->api('POST', $url.'/table', ['tableIds' => [$t4, $t5]]);
        self::assertResponseIsSuccessful();
        $this->api('POST', $url.'/arrived');
        self::assertSame([true, true], [$plan()[$t4]['now'], $plan()[$t5]['now']]);
        $this->api('POST', $url.'/left');
        self::assertSame([null, null], [$plan()[$t4], $plan()[$t5]]);
    }

    /** Demande en ligne : tables réunies choisies avant la confirmation, gardées à la confirmation */
    public function testJoinedTablesAreKeptWhenTheRequestIsConfirmed(): void
    {
        $owner = $this->createCafe('Resto Demande Groupe', type: BusinessType::Restaurant);
        $this->loginAs($owner);
        $this->api('PUT', '/api/tables', ['count' => 3]);
        $book = $this->api('GET', '/api/reservations');
        [$t1, $t2] = array_column($book['tables'], 'id');
        $token = explode('/', (string) parse_url((string) $book['onlineUrl'], \PHP_URL_PATH))[2];
        $this->publicPost('/menu/'.$token.'/reservations', ['name' => 'Leila', 'phone' => '55123456', 'partySize' => 7, 'startsAt' => $this->at('+2 days', '20:00')]);
        self::assertResponseStatusCodeSame(201);
        $this->loginAs($owner);
        $id = $this->api('GET', '/api/reservations')['pending'][0]['id'];
        $this->api('POST', '/api/reservations/'.$id.'/table', ['tableIds' => [$t1, $t2]]);
        self::assertResponseIsSuccessful();
        $confirmed = $this->api('POST', '/api/reservations/'.$id.'/confirm', ['tableId' => $t1]);
        self::assertSame(['confirmed', [$t1, $t2]], [$confirmed['status'], $confirmed['tableIds']]);

        // Une des tables réunies ne peut pas être retirée de la salle tant que le groupe l'attend
        $error = $this->api('PUT', '/api/tables', ['count' => 1]);
        self::assertResponseStatusCodeSame(422);
        self::assertStringContainsString('Table 2 est réservée le', json_encode($error, \JSON_UNESCAPED_UNICODE));
        self::assertCount(3, $this->api('GET', '/api/tables')['tables']);
        $kept = $this->api('PUT', '/api/reservations/'.$id, ['name' => 'Leila', 'phone' => '55123456', 'partySize' => 8, 'startsAt' => $this->at('+2 days', '20:00'), 'tableId' => $t1]);
        self::assertSame([$t1, $t2], $kept['tableIds']);
    }

    public function testJoinedTablesCustomerChangeAndAutomaticReminder(): void
    {
        $owner = $this->createCafe('Resto Démo Tables', type: BusinessType::Restaurant);
        $this->loginAs($owner);
        $this->api('PUT', '/api/tables', ['count' => 3]);
        $book = $this->api('GET', '/api/reservations');
        [$t1, $t2, $t3] = $book['tables'];
        $token = explode('/', (string) parse_url((string) $book['onlineUrl'], \PHP_URL_PATH))[2];

        // Grand groupe : deux tables réunies, puis la table 2 n'est plus libre à cette heure
        $r = $this->api('POST', '/api/reservations', ['name' => 'Famille', 'phone' => '22333444', 'partySize' => 8, 'startsAt' => $this->at('+1 day', '20:00')]);
        $joined = $this->api('POST', '/api/reservations/'.$r['id'].'/table', ['tableIds' => [$t1['id'], $t2['id']]]);
        self::assertResponseIsSuccessful();
        self::assertSame([$t1['id'], $t2['id']], $joined['tableIds']);
        self::assertStringContainsString(' + ', (string) $joined['table']);
        $this->api('POST', '/api/reservations', ['name' => 'Autre', 'phone' => '22555666', 'partySize' => 2, 'startsAt' => $this->at('+1 day', '20:30'), 'tableId' => $t2['id']]);
        self::assertResponseStatusCodeSame(422);
        $this->api('POST', '/api/reservations', ['name' => 'Autre', 'phone' => '22555666', 'partySize' => 2, 'startsAt' => $this->at('+1 day', '20:30'), 'tableId' => $t3['id']]);
        self::assertResponseStatusCodeSame(201);

        // Le client change l'heure depuis sa page : la demande repasse en attente, sans table
        $this->logout();
        $url = (string) parse_url((string) $r['ticketUrl'], \PHP_URL_PATH);
        $this->client->request('GET', $url);
        self::assertStringContainsString('Changer l\'heure ou le nombre de personnes', (string) $this->client->getResponse()->getContent());
        $changed = $this->publicPost($url.'/change', ['startsAt' => $this->at('+1 day', '21:00'), 'partySize' => 6]);
        self::assertResponseIsSuccessful();
        self::assertSame(['pending', 6], [$changed['status'], $changed['partySize']]);
        $this->publicPost($url.'/change', ['startsAt' => $this->at('+1 day', '04:00'), 'partySize' => 6]);
        self::assertResponseStatusCodeSame(422);

        // Rappels automatiques : la commande lancée chaque minute tourne sans erreur
        $tester = new \Symfony\Component\Console\Tester\CommandTester((new \Symfony\Bundle\FrameworkBundle\Console\Application(self::$kernel))->find('app:reservations:remind'));
        self::assertSame(0, $tester->execute([]));
    }

    public function testCustomerChangesAReservationAfterMidnightWithoutMovingTheDay(): void
    {
        $owner = $this->createCafe('Resto de nuit', type: BusinessType::Restaurant);
        $this->loginAs($owner);
        $evening = Reservations::now()->modify('+3 days');
        // Service de 18:00 à 02:00 ; le lendemain est fermé, la soirée choisie reste ouverte
        $this->api('PUT', '/api/reservations/settings', ['openFrom' => '18:00', 'openTo' => '02:00', 'closedDates' => [$evening->modify('+1 day')->format('Y-m-d')]]);
        self::assertResponseIsSuccessful();
        $token = explode('/', (string) parse_url((string) $this->api('GET', '/api/reservations')['onlineUrl'], \PHP_URL_PATH))[2];
        $url = $this->publicPost('/menu/'.$token.'/reservations', ['name' => 'Leïla', 'phone' => '22333444', 'partySize' => 2, 'startsAt' => $evening->format('Y-m-d').'T00:30'])['url'];
        self::assertResponseStatusCodeSame(201);
        $night = $evening->modify('+1 day')->format('Y-m-d').'T00:30';

        // La page propose la date de la soirée ; changer seulement le nombre de personnes garde la même nuit
        $this->client->request('GET', $url);
        $form = $this->client->getCrawler()->filter('#change');
        self::assertSame([$evening->format('Y-m-d'), '00:30'], [$date = $form->filter('[name=date]')->attr('value'), $time = $form->filter('[name=time]')->attr('value')]);
        self::assertStringContainsString('Après minuit', $form->text());
        for ($size = 3; $size <= 4; ++$size) {
            $changed = $this->publicPost($url.'/change', ['startsAt' => $date.'T'.$time, 'partySize' => $size]);
            self::assertResponseIsSuccessful();
            self::assertSame([$night, $size], [$changed['startsAt'], $changed['partySize']]);
        }

        // Pour l'équipe non plus, ce n'est pas un jour fermé
        $this->loginAs($owner);
        $r = $this->api('POST', '/api/reservations', ['name' => 'Ali', 'phone' => '22111222', 'partySize' => 2, 'startsAt' => $night]);
        self::assertNull($r['warning']);
    }
}
