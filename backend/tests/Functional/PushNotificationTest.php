<?php

namespace App\Tests\Functional;

use App\Service\Push\WebPush;

/** Notification push quand une demande de l'équipe arrive. */
class PushNotificationTest extends ApiTestCase
{
    public function testEncryptionCanBeReadByTheBrowser(): void
    {
        // Le « navigateur » : sa paire de clés et son secret
        $browser = openssl_pkey_new(['curve_name' => 'prime256v1', 'private_key_type' => \OPENSSL_KEYTYPE_EC]);
        $uaPublic = WebPush::rawPublic($browser);
        $auth = random_bytes(16);
        $body = WebPush::encrypt('{"title":"Bonjour"}', $uaPublic, $auth);

        // Déchiffrement côté navigateur (RFC 8291)
        $salt = substr($body, 0, 16);
        self::assertSame(4096, unpack('N', substr($body, 16, 4))[1]);
        self::assertSame(65, \ord($body[20]));
        $asPublic = substr($body, 21, 65);
        $cipher = substr($body, 86, -16);
        $tag = substr($body, -16);
        $secret = openssl_pkey_derive(WebPush::publicKeyFromRaw($asPublic), $browser, 32);
        $ikm = hash_hkdf('sha256', $secret, 32, "WebPush: info\x00".$uaPublic.$asPublic, $auth);
        $cek = hash_hkdf('sha256', $ikm, 16, "Content-Encoding: aes128gcm\x00", $salt);
        $nonce = hash_hkdf('sha256', $ikm, 12, "Content-Encoding: nonce\x00", $salt);
        self::assertSame("{\"title\":\"Bonjour\"}\x02", openssl_decrypt($cipher, 'aes-128-gcm', $cek, \OPENSSL_RAW_DATA, $nonce, $tag));
    }

    public function testVapidSignatureIsValid(): void
    {
        self::bootKernel();
        $push = static::getContainer()->get(WebPush::class);
        $header = $push->vapidHeader('https://fcm.googleapis.com/fcm/send/abc');
        self::assertSame(1, preg_match('/^vapid t=([^.]+)\.([^.]+)\.([^,]+), k=(.+)$/', $header, $m));
        self::assertSame($push->publicKey(), $m[4]);
        self::assertSame('https://fcm.googleapis.com', json_decode(WebPush::unb64($m[2]), true)['aud']);
        // Signature r||s → DER, vérifiée avec la clé publique annoncée
        $raw = WebPush::unb64($m[3]);
        $int = static function (string $v): string {
            $v = ltrim($v, "\x00");
            $v = (\ord($v[0]) > 0x7F ? "\x00" : '').$v;

            return "\x02".\chr(\strlen($v)).$v;
        };
        $seq = $int(substr($raw, 0, 32)).$int(substr($raw, 32));
        $der = "\x30".\chr(\strlen($seq)).$seq;
        self::assertSame(1, openssl_verify($m[1].'.'.$m[2], $der, WebPush::publicKeyFromRaw(WebPush::unb64($m[4])), \OPENSSL_ALGO_SHA256));
        // On n'envoie qu'aux services des navigateurs
        self::assertFalse(WebPush::allowedEndpoint('https://intranet.local/push'));
        self::assertFalse(WebPush::allowedEndpoint('http://fcm.googleapis.com/x'));
        self::assertTrue(WebPush::allowedEndpoint('https://web.push.apple.com/abc'));
    }

    public function testOwnerIsNotifiedWhenARequestArrives(): void
    {
        $owner = $this->createCafe('Café Push');
        $this->loginAs($owner);
        $sami = $this->api('POST', '/api/employees', ['name' => 'Sami'])['id'];
        $password = $this->api('POST', '/api/accounts', ['email' => 'sami.p@example.test', 'name' => 'Sami', 'role' => 'employee', 'employeeId' => $sami])['temporaryPassword'];

        $key = $this->api('GET', '/api/push');
        self::assertTrue($key['enabled']);
        self::assertSame(65, \strlen(WebPush::unb64($key['publicKey'])));
        $browser = WebPush::rawPublic(openssl_pkey_new(['curve_name' => 'prime256v1', 'private_key_type' => \OPENSSL_KEYTYPE_EC]));
        $keys = ['p256dh' => WebPush::b64($browser), 'auth' => WebPush::b64(random_bytes(16))];
        $this->api('POST', '/api/push', ['endpoint' => 'https://intranet.local/x', 'keys' => $keys]);
        self::assertResponseStatusCodeSame(422);
        $this->api('POST', '/api/push', ['endpoint' => 'https://fcm.googleapis.com/fcm/send/owner-1', 'keys' => $keys]);
        self::assertResponseStatusCodeSame(201);

        // L'employé envoie une demande : le propriétaire est prévenu
        $this->logout();
        $this->useToken($this->api('POST', '/api/login', ['email' => 'sami.p@example.test', 'password' => $password])['token']);
        $this->api('PATCH', '/api/me', ['currentPassword' => $password, 'newPassword' => $password.'-perso']);
        $requestId = $this->api('POST', '/api/staff-requests', ['kind' => 'leave', 'startDate' => '2026-12-28', 'endDate' => '2026-12-29'])['id'];
        self::assertResponseStatusCodeSame(201);

        $sent = static::getContainer()->get(WebPush::class)->sent;
        self::assertCount(1, $sent);
        self::assertSame('https://fcm.googleapis.com/fcm/send/owner-1', $sent[0]['endpoint']);
        self::assertSame('Nouvelle demande de Sami', $sent[0]['title']);
        self::assertStringContainsString('du 28/12/2026 au 29/12/2026', $sent[0]['body']);

        // L'employé s'abonne ; le propriétaire accepte : l'employé est prévenu
        $this->api('POST', '/api/push', ['endpoint' => 'https://fcm.googleapis.com/fcm/send/sami-1', 'keys' => $keys]);
        self::assertResponseStatusCodeSame(201);
        $this->logout();
        $this->loginAs($owner);
        $this->api('PUT', '/api/staff-requests/'.$requestId.'/decision', ['status' => 'approved', 'answer' => 'Bonnes vacances']);
        self::assertResponseIsSuccessful();
        $sent = static::getContainer()->get(WebPush::class)->sent;
        $last = end($sent);
        self::assertSame('https://fcm.googleapis.com/fcm/send/sami-1', $last['endpoint']);
        self::assertSame('Votre demande est acceptée', $last['title']);
        self::assertStringContainsString('Bonnes vacances', $last['body']);
    }
}
