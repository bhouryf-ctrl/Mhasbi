<?php

namespace App\Security;

/**
 * Codes à usage unique (RFC 6238, TOTP) : 6 chiffres qui changent toutes les 30 secondes,
 * donnés par une application d'authentification (Google Authenticator, Microsoft Authenticator…).
 */
final class Totp
{
    private const ALPHABET = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
    public const PERIOD = 30;

    /** Clé secrète en base 32 (160 bits). */
    public static function newSecret(): string
    {
        $bits = '';
        foreach (str_split(random_bytes(20)) as $byte) {
            $bits .= str_pad(decbin(\ord($byte)), 8, '0', \STR_PAD_LEFT);
        }

        return implode('', array_map(static fn (string $chunk) => self::ALPHABET[bindec($chunk)], str_split($bits, 5)));
    }

    /** Adresse à scanner (QR code) dans l'application d'authentification. */
    public static function uri(string $secret, string $account, string $issuer = 'Mhasbi'): string
    {
        return sprintf('otpauth://totp/%s:%s?secret=%s&issuer=%s&period=%d&digits=6', rawurlencode($issuer), rawurlencode($account), $secret, rawurlencode($issuer), self::PERIOD);
    }

    /**
     * Pas de temps du code reçu s'il est juste (une période d'écart tolérée pour l'horloge du téléphone), sinon null.
     * Un pas déjà utilisé ($after) est refusé : un code ne sert qu'une fois.
     */
    public static function verify(string $secret, string $code, ?int $after = null, ?int $now = null): ?int
    {
        $code = preg_replace('/\s+/', '', $code) ?? '';
        if (1 !== preg_match('/^\d{6}$/', $code)) {
            return null;
        }
        $step = intdiv($now ?? time(), self::PERIOD);
        foreach ([$step, $step - 1, $step + 1] as $s) {
            if ((null === $after || $s > $after) && hash_equals(self::code($secret, $s), $code)) {
                return $s;
            }
        }

        return null;
    }

    public static function code(string $secret, int $step): string
    {
        $hash = hash_hmac('sha1', pack('J', $step), self::decode($secret), true);
        $offset = \ord($hash[19]) & 0x0F;
        $value = ((\ord($hash[$offset]) & 0x7F) << 24) | (\ord($hash[$offset + 1]) << 16) | (\ord($hash[$offset + 2]) << 8) | \ord($hash[$offset + 3]);

        return str_pad((string) ($value % 1_000_000), 6, '0', \STR_PAD_LEFT);
    }

    private static function decode(string $secret): string
    {
        $bits = '';
        foreach (str_split(strtoupper($secret)) as $char) {
            $i = strpos(self::ALPHABET, $char);
            if (false !== $i) {
                $bits .= str_pad(decbin($i), 5, '0', \STR_PAD_LEFT);
            }
        }

        return implode('', array_map(static fn (string $byte) => \chr(bindec($byte)), str_split(substr($bits, 0, intdiv(\strlen($bits), 8) * 8), 8)));
    }
}
