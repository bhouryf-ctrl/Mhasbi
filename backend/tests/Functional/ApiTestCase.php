<?php

namespace App\Tests\Functional;

use App\Enum\BusinessType;
use App\Entity\User;
use App\Service\Onboarding\CafeOnboarding;
use Symfony\Bundle\FrameworkBundle\KernelBrowser;
use Symfony\Bundle\FrameworkBundle\Test\WebTestCase;
use Symfony\Component\HttpFoundation\File\UploadedFile;

abstract class ApiTestCase extends WebTestCase
{
    protected const PASSWORD = 'mot-de-passe-solide';

    protected KernelBrowser $client;
    private ?string $token = null;

    protected function setUp(): void
    {
        $this->client = static::createClient();
        // Les compteurs de tentatives de connexion repartent de zéro à chaque test
        static::getContainer()->get('cache.rate_limiter')->clear();
    }

    protected function createCafe(string $name = 'Café du Port', ?string $email = null, BusinessType $type = BusinessType::Cafe): User
    {
        $email ??= sprintf('gerant-%s@example.test', bin2hex(random_bytes(4)));

        return static::getContainer()->get(CafeOnboarding::class)->create($name, $email, self::PASSWORD, $type);
    }

    /** Campagne de paie : calculer puis valider (mot de passe) un mois, avant de le clôturer. */
    protected function validatePayroll(string $month): void
    {
        $this->api('POST', '/api/payroll/compute', ['month' => $month]);
        self::assertResponseIsSuccessful();
        $this->api('POST', '/api/payroll/validate', ['month' => $month, 'password' => self::PASSWORD]);
        self::assertResponseIsSuccessful();
    }

    /** Se connecte et utilise ce jeton pour les requêtes suivantes. */
    protected function loginAs(User $user): void
    {
        $this->token = null;
        $data = $this->api('POST', '/api/login', ['email' => $user->getEmail(), 'password' => self::PASSWORD]);
        self::assertResponseIsSuccessful();
        $this->token = $data['token'];
    }

    /** Utilise un jeton reçu autrement que par /api/login (inscription). */
    protected function useToken(?string $token): void
    {
        $this->token = $token;
    }

    protected function logout(): void
    {
        $this->token = null;
    }

    /** @return array<mixed> réponse JSON décodée */
    protected function api(string $method, string $uri, ?array $body = null): array
    {
        $this->client->request($method, $uri, server: $this->headers(['CONTENT_TYPE' => 'application/json']), content: null === $body ? null : json_encode($body));

        return $this->decode();
    }

    /** Requête brute authentifiée (images, PDF...). */
    protected function rawGet(string $uri): void
    {
        $this->client->request('GET', $uri, server: $this->headers());
    }

    /** Envoie des pages de document (PNG minimal) en multipart. */
    protected function upload(string $uri, int $pages = 1, array $fields = [], string $content = self::PNG): array
    {
        $files = [];
        for ($i = 0; $i < $pages; ++$i) {
            $path = tempnam(sys_get_temp_dir(), 'page');
            file_put_contents($path, base64_decode($content, true) ?: $content);
            $files[] = new UploadedFile($path, "page$i.png", null, null, true);
        }
        $this->client->request('POST', $uri, $fields, ['pages' => $files], $this->headers());

        return $this->decode();
    }

    /** Recherche un élément par son nom dans une liste JSON. */
    protected static function byName(array $items, string $name, string $key = 'name'): array
    {
        foreach ($items as $item) {
            if ($item[$key] === $name) {
                return $item;
            }
        }
        self::fail("« $name » introuvable.");
    }

    /** En-têtes d'authentification pour une requête construite à la main. */
    protected function authServer(): array
    {
        return $this->headers();
    }

    protected function headers(array $extra = []): array
    {
        return null === $this->token ? $extra : [...$extra, 'HTTP_AUTHORIZATION' => 'Bearer '.$this->token];
    }

    protected function decode(): array
    {
        $content = (string) $this->client->getResponse()->getContent();

        return '' === $content ? [] : (json_decode($content, true) ?? []);
    }

    /** Image PNG 1×1 pixel. */
    protected const PNG = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';
}
