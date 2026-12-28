<?php

namespace App\Service\Push;

use App\Entity\PushSubscription;
use App\Entity\User;
use Doctrine\ORM\EntityManagerInterface;
use GuzzleHttp\Client;
use Psr\Log\LoggerInterface;
use Symfony\Component\DependencyInjection\Attribute\Autowire;

/**
 * Notifications push du navigateur (norme Web Push : VAPID, RFC 8292 ; chiffrement aes128gcm, RFC 8291).
 * Sans dépendance : la clé VAPID est tirée du secret de l'application (APP_SECRET), elle n'est écrite nulle part.
 */
final class WebPush
{
    /** Services de notification des navigateurs : on n'envoie rien ailleurs. */
    private const HOSTS = ['fcm.googleapis.com', 'updates.push.services.mozilla.com', 'web.push.apple.com', 'push.apple.com', 'notify.windows.com', 'push.services.mozilla.com'];

    /** @var list<array{endpoint: string, title: string, body: string}> envois en test (pas de réseau) */
    public array $sent = [];

    private ?\OpenSSLAsymmetricKey $key = null;
    private ?string $publicKey = null;

    public function __construct(
        private readonly EntityManagerInterface $em,
        private readonly LoggerInterface $logger,
        #[Autowire('%kernel.secret%')] private readonly string $secret,
        #[Autowire('%kernel.environment%')] private readonly string $environment,
    ) {
    }

    public function enabled(): bool
    {
        return '' !== $this->secret && 'change-me-in-env-local' !== $this->secret;
    }

    /** Clé publique VAPID (base64url) que le navigateur demande pour s'abonner. */
    public function publicKey(): string
    {
        $this->loadKey();

        return self::b64($this->publicKey);
    }

    public static function allowedEndpoint(string $endpoint): bool
    {
        $parts = parse_url($endpoint);
        if (false === $parts || 'https' !== ($parts['scheme'] ?? null) || !isset($parts['host']) || isset($parts['user']) || isset($parts['port'])) {
            return false;
        }
        $host = strtolower($parts['host']);
        foreach (self::HOSTS as $allowed) {
            if ($host === $allowed || str_ends_with($host, '.'.$allowed)) {
                return true;
            }
        }

        return false;
    }

    /**
     * Prévenir des comptes sur tous leurs navigateurs abonnés. Une erreur d'envoi ne bloque jamais l'action en cours.
     *
     * @param iterable<User> $users
     */
    public function notify(iterable $users, string $title, string $body, string $url = '/app/', string $tag = 'mhasbi'): int
    {
        if (!$this->enabled()) {
            return 0;
        }
        $ids = [];
        foreach ($users as $user) {
            // Un navigateur appartient à la personne : elle est prévenue pour tous ses établissements
            $ids[] = $user->getMain()->getId();
        }
        if ([] === $ids) {
            return 0;
        }

        return $this->send($this->em->getRepository(PushSubscription::class)->findBy(['user' => $ids]), $title, $body, $url, $tag);
    }

    /** Prévenir le client d'une réservation, sur les navigateurs abonnés depuis sa page de suivi. */
    public function notifyReservation(\App\Entity\Reservation $reservation, string $title, string $body, string $url): int
    {
        if (!$this->enabled() || null === $reservation->getId()) {
            return 0;
        }

        return $this->send($this->em->getRepository(PushSubscription::class)->findBy(['reservation' => $reservation]), $title, $body, $url, 'reservation-'.$reservation->getId());
    }

    /** Enregistre (ou met à jour) l'abonnement d'un navigateur pour un compte ou une réservation. */
    public function subscribe(?User $user, ?\App\Entity\Reservation $reservation, string $endpoint, string $p256dh, string $auth): void
    {
        if (\strlen($endpoint) > 2000 || !self::allowedEndpoint($endpoint) || 65 !== \strlen(self::unb64($p256dh)) || 16 !== \strlen(self::unb64($auth))) {
            throw new \App\Exception\BusinessRuleException(['Ce navigateur ne peut pas recevoir de notifications.']);
        }
        $user = $user?->getMain();
        $repository = $this->em->getRepository(PushSubscription::class);
        $existing = null === $reservation ? $repository->findOneBy(['endpoint' => $endpoint, 'reservation' => null]) : $repository->findOneBy(['endpoint' => $endpoint, 'reservation' => $reservation]);
        if (null !== $existing) {
            $existing->update($user, $p256dh, $auth);
        } else {
            $this->em->persist(new PushSubscription($user, $endpoint, $p256dh, $auth, $reservation));
        }
        $this->em->flush();
    }

    /** @param list<PushSubscription> $subscriptions */
    private function send(array $subscriptions, string $title, string $body, string $url, string $tag): int
    {
        $payload = (string) json_encode(['title' => $title, 'body' => $body, 'url' => $url, 'tag' => $tag], \JSON_UNESCAPED_UNICODE | \JSON_UNESCAPED_SLASHES);
        $count = 0;
        $gone = false;
        foreach ($subscriptions as $subscription) {
            try {
                $status = $this->deliver($subscription, $payload);
                if (\in_array($status, [404, 410], true)) {
                    // Le navigateur s'est désabonné : on l'oublie
                    $this->em->remove($subscription);
                    $gone = true;
                } elseif ($status >= 200 && $status < 300) {
                    ++$count;
                } else {
                    $this->logger->warning(sprintf('Notification push refusée (%d).', $status));
                }
            } catch (\Throwable $e) {
                $this->logger->warning('Notification push non envoyée : '.$e->getMessage());
            }
        }
        if ($gone) {
            $this->em->flush();
        }

        return $count;
    }

    private function deliver(PushSubscription $subscription, string $payload): int
    {
        $endpoint = $subscription->getEndpoint();
        if (!self::allowedEndpoint($endpoint)) {
            return 410;
        }
        if ('test' === $this->environment) {
            $data = json_decode($payload, true);
            $this->sent[] = ['endpoint' => $endpoint, 'title' => $data['title'], 'body' => $data['body']];

            return 201;
        }
        $body = self::encrypt($payload, self::unb64($subscription->getP256dh()), self::unb64($subscription->getAuth()));
        $response = (new Client(['timeout' => 5.0, 'http_errors' => false]))->post($endpoint, [
            'headers' => [
                'Authorization' => $this->vapidHeader($endpoint),
                'Content-Encoding' => 'aes128gcm',
                'Content-Type' => 'application/octet-stream',
                'TTL' => '86400',
                'Urgency' => 'high',
            ],
            'body' => $body,
        ]);

        return $response->getStatusCode();
    }

    /** En-tête « vapid t=…, k=… » : un jeton signé ES256 pour le service du navigateur (RFC 8292). */
    public function vapidHeader(string $endpoint): string
    {
        $this->loadKey();
        $parts = parse_url($endpoint);
        $header = self::b64((string) json_encode(['typ' => 'JWT', 'alg' => 'ES256']));
        $claims = self::b64((string) json_encode(['aud' => $parts['scheme'].'://'.$parts['host'], 'exp' => time() + 12 * 3600, 'sub' => 'https://mhasbi.app'], \JSON_UNESCAPED_SLASHES));
        openssl_sign($header.'.'.$claims, $der, $this->key, \OPENSSL_ALGO_SHA256);

        return sprintf('vapid t=%s.%s.%s, k=%s', $header, $claims, self::b64(self::derToRaw($der)), self::b64($this->publicKey));
    }

    /**
     * Chiffre le message pour un navigateur (RFC 8291, aes128gcm, un seul bloc).
     *
     * @param string $uaPublic clé publique du navigateur (65 octets, non compressée)
     * @param string $authSecret secret du navigateur (16 octets)
     */
    public static function encrypt(string $payload, string $uaPublic, string $authSecret, ?\OpenSSLAsymmetricKey $ephemeral = null, ?string $salt = null): string
    {
        if (65 !== \strlen($uaPublic) || "\x04" !== $uaPublic[0] || 16 !== \strlen($authSecret)) {
            throw new \InvalidArgumentException('Clés du navigateur invalides.');
        }
        $ephemeral ??= openssl_pkey_new(['curve_name' => 'prime256v1', 'private_key_type' => \OPENSSL_KEYTYPE_EC]);
        $asPublic = self::rawPublic($ephemeral);
        $secret = openssl_pkey_derive(self::publicKeyFromRaw($uaPublic), $ephemeral, 32);
        if (false === $secret) {
            throw new \RuntimeException('Échange de clés impossible.');
        }
        $ikm = hash_hkdf('sha256', $secret, 32, "WebPush: info\x00".$uaPublic.$asPublic, $authSecret);
        $salt ??= random_bytes(16);
        $cek = hash_hkdf('sha256', $ikm, 16, "Content-Encoding: aes128gcm\x00", $salt);
        $nonce = hash_hkdf('sha256', $ikm, 12, "Content-Encoding: nonce\x00", $salt);
        $cipher = openssl_encrypt($payload."\x02", 'aes-128-gcm', $cek, \OPENSSL_RAW_DATA, $nonce, $tag);

        return $salt.pack('N', 4096).\chr(65).$asPublic.$cipher.$tag;
    }

    /** Clé publique brute (0x04 || x || y) d'une clé EC P-256. */
    public static function rawPublic(\OpenSSLAsymmetricKey $key): string
    {
        $ec = openssl_pkey_get_details($key)['ec'];

        return "\x04".str_pad($ec['x'], 32, "\x00", \STR_PAD_LEFT).str_pad($ec['y'], 32, "\x00", \STR_PAD_LEFT);
    }

    public static function publicKeyFromRaw(string $raw): \OpenSSLAsymmetricKey
    {
        $der = hex2bin('3059301306072a8648ce3d020106082a8648ce3d030107034200').$raw;
        $pem = "-----BEGIN PUBLIC KEY-----\n".chunk_split(base64_encode($der), 64, "\n")."-----END PUBLIC KEY-----\n";
        $key = openssl_pkey_get_public($pem);
        if (false === $key) {
            throw new \InvalidArgumentException('Clé publique du navigateur invalide.');
        }

        return $key;
    }

    /** Clé VAPID : nombre secret tiré d'APP_SECRET ; OpenSSL en déduit la clé publique. */
    private function loadKey(): void
    {
        if (null !== $this->key) {
            return;
        }
        $d = hash_hmac('sha256', 'mhasbi-web-push-vapid', $this->secret, true);
        $der = hex2bin('30310201010420').$d.hex2bin('a00a06082a8648ce3d030107');
        $key = openssl_pkey_get_private("-----BEGIN EC PRIVATE KEY-----\n".chunk_split(base64_encode($der), 64, "\n")."-----END EC PRIVATE KEY-----\n");
        if (false === $key) {
            throw new \RuntimeException('Clé de notification impossible à préparer.');
        }
        $this->key = $key;
        $this->publicKey = self::rawPublic($key);
    }

    /** Signature ECDSA DER → r || s (64 octets) comme l'attend JWT. */
    private static function derToRaw(string $der): string
    {
        $offset = 2;
        $out = '';
        for ($i = 0; $i < 2; ++$i) {
            $len = \ord($der[$offset + 1]);
            $int = ltrim(substr($der, $offset + 2, $len), "\x00");
            $out .= str_pad($int, 32, "\x00", \STR_PAD_LEFT);
            $offset += 2 + $len;
        }

        return $out;
    }

    public static function b64(string $bytes): string
    {
        return rtrim(strtr(base64_encode($bytes), '+/', '-_'), '=');
    }

    public static function unb64(string $text): string
    {
        return (string) base64_decode(strtr($text, '-_', '+/'), true);
    }
}
