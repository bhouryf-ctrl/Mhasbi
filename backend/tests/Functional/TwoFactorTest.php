<?php

namespace App\Tests\Functional;

use App\Security\Totp;

/** Double authentification facultative : activation, connexion avec le code, codes faux, désactivation. */
final class TwoFactorTest extends ApiTestCase
{
    public function testCodesFromTheAuthenticatorAppProtectTheLogin(): void
    {
        $owner = $this->createCafe('Café protégé');
        $this->loginAs($owner);
        self::assertFalse($this->api('GET', '/api/me')['twoFactor']);

        // Sans le mot de passe : refusé (une session volée ne verrouille pas le compte)
        $this->api('POST', '/api/me/two-factor', ['password' => 'faux']);
        self::assertResponseStatusCodeSame(422);
        $setup = $this->api('POST', '/api/me/two-factor', ['password' => self::PASSWORD]);
        self::assertResponseIsSuccessful();
        self::assertStringStartsWith('otpauth://totp/Mhasbi:', $setup['uri']);
        self::assertStringStartsWith('data:image/png;base64,', $setup['qr']);
        $secret = $setup['secret'];

        $this->api('POST', '/api/me/two-factor/enable', ['code' => '000000' === Totp::code($secret, intdiv(time(), 30)) ? '111111' : '000000']);
        self::assertResponseStatusCodeSame(422);
        $this->api('POST', '/api/me/two-factor/enable', ['code' => Totp::code($secret, intdiv(time(), 30) - 1)]);
        self::assertResponseIsSuccessful();
        self::assertTrue($this->api('GET', '/api/me')['twoFactor']);

        // Mot de passe seul : le code est demandé, pas de jeton
        $this->logout();
        $asked = $this->api('POST', '/api/login', ['email' => $owner->getEmail(), 'password' => self::PASSWORD]);
        self::assertResponseStatusCodeSame(401);
        self::assertTrue($asked['twoFactor']);
        self::assertArrayNotHasKey('token', $asked);

        // Le code déjà utilisé à l'activation ne sert plus ; le code actuel ouvre la session
        $this->api('POST', '/api/login', ['email' => $owner->getEmail(), 'password' => self::PASSWORD, 'code' => Totp::code($secret, intdiv(time(), 30) - 1)]);
        self::assertResponseStatusCodeSame(401);
        $ok = $this->api('POST', '/api/login', ['email' => $owner->getEmail(), 'password' => self::PASSWORD, 'code' => Totp::code($secret, intdiv(time(), 30))]);
        self::assertResponseIsSuccessful();
        self::assertNotEmpty($ok['token']);

        // Désactivation : mot de passe et code (le code suivant, l'actuel étant déjà utilisé)
        $this->useToken($ok['token']);
        $this->api('POST', '/api/me/two-factor/disable', ['password' => 'faux-mot-de-passe', 'code' => Totp::code($secret, intdiv(time(), 30) + 1)]);
        self::assertResponseStatusCodeSame(422);
        $this->api('POST', '/api/me/two-factor/disable', ['password' => self::PASSWORD, 'code' => Totp::code($secret, intdiv(time(), 30) + 1)]);
        self::assertResponseIsSuccessful();
        $this->logout();
        $this->loginAs($owner);
    }

    public function testWrongCodesAreBlockedAfterFiveTries(): void
    {
        $owner = $this->createCafe('Café essais');
        $this->loginAs($owner);
        $secret = $this->api('POST', '/api/me/two-factor', ['password' => self::PASSWORD])['secret'];
        $this->api('POST', '/api/me/two-factor/enable', ['code' => Totp::code($secret, intdiv(time(), 30))]);
        $this->logout();
        $wrong = '000000' === Totp::code($secret, intdiv(time(), 30)) ? '111111' : '000000';
        for ($i = 0; $i < 5; ++$i) {
            $this->api('POST', '/api/login', ['email' => $owner->getEmail(), 'password' => self::PASSWORD, 'code' => $wrong]);
            self::assertResponseStatusCodeSame(401);
        }
        $this->api('POST', '/api/login', ['email' => $owner->getEmail(), 'password' => self::PASSWORD, 'code' => Totp::code($secret, intdiv(time(), 30) + 1)]);
        self::assertResponseStatusCodeSame(429);
    }

    public function testTheCodeMatchesTheStandardTestVector(): void
    {
        // RFC 6238, annexe B : clé « 12345678901234567890 », t = 59 s → 287082 (8 chiffres 94287082)
        self::assertSame('287082', Totp::code('GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ', 1));
        self::assertNull(Totp::verify('GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ', '12345', now: 59));
        self::assertSame(1, Totp::verify('GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ', '287 082', now: 59));
    }
}
