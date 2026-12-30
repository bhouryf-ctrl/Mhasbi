<?php

namespace App\Api;

use App\Exception\BusinessRuleException;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\HttpKernel\Exception\BadRequestHttpException;

/**
 * Lecture typée du corps JSON d'une requête. Une valeur au mauvais format
 * renvoie une erreur 422 lisible par le gérant.
 */
final class Payload
{
    /** Plus grand entier accepté : sous la limite des colonnes entières (2 147 483 647). */
    public const MAX_INT = 2_000_000_000;

    /** Dates acceptées : de 2000 à deux ans après aujourd'hui (une date en 1800 ou 2099 est une faute de frappe). */
    public const MIN_YEAR = 2000;

    /** @param array<string, mixed> $data */
    private function __construct(private readonly array $data)
    {
    }

    public static function fromRequest(Request $request): self
    {
        if ('' === $request->getContent()) {
            return new self([]);
        }
        try {
            $data = json_decode($request->getContent(), true, 32, \JSON_THROW_ON_ERROR);
        } catch (\JsonException) {
            throw new BadRequestHttpException('Corps JSON invalide.');
        }
        if (!\is_array($data)) {
            throw new BadRequestHttpException('Un objet JSON est attendu.');
        }

        return new self($data);
    }

    /** @param array<string, mixed> $data */
    public static function fromArray(array $data): self
    {
        return new self($data);
    }

    public function has(string $key): bool
    {
        return \array_key_exists($key, $this->data);
    }

    /** Présent et vide (null) : pour distinguer « effacer » de « ne pas toucher » */
    public function isNull(string $key): bool
    {
        return \array_key_exists($key, $this->data) && null === $this->data[$key];
    }

    public function string(string $key, ?string $default = null, int $maxLength = 255): ?string
    {
        $value = $this->data[$key] ?? $default;
        if (null === $value) {
            return null;
        }
        if (!\is_string($value) && !\is_int($value)) {
            $this->fail($key, 'texte attendu');
        }
        // Caractères de contrôle (nul, échappements…) retirés : ils n'ont rien à faire dans un nom ou une note,
        // et feraient échouer la base ou les exports. Les retours à la ligne sont gardés.
        if (!mb_check_encoding((string) $value, 'UTF-8')) {
            $this->fail($key, 'texte illisible');
        }
        $value = trim((string) preg_replace('/[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]/u', '', (string) $value));
        if (mb_strlen($value) > $maxLength) {
            $this->fail($key, sprintf('%d caractères au plus', $maxLength));
        }

        return $value;
    }

    public function requiredString(string $key, int $maxLength = 255): string
    {
        $value = $this->string($key, null, $maxLength);
        if (null === $value || '' === $value) {
            $this->fail($key, 'obligatoire');
        }

        return $value;
    }

    public function int(string $key, ?int $default = null): ?int
    {
        $value = $this->data[$key] ?? $default;
        if (null === $value) {
            return null;
        }
        if (\is_string($value) && preg_match('/^-?\d{1,18}$/', $value)) {
            $value = (int) $value;
        }
        if (!\is_int($value)) {
            $this->fail($key, 'nombre entier attendu');
        }
        // Les colonnes de la base sont des entiers 32 bits (2 147 483,647 DT au plus) : une faute de frappe
        // (des zéros en trop) reçoit un message clair au lieu d'une erreur du serveur
        if (abs($value) > self::MAX_INT) {
            $this->fail($key, 'nombre trop grand');
        }

        return $value;
    }

    /** Entier positif ou nul (montant, quantité, prix). */
    public function positiveInt(string $key, ?int $default = null): ?int
    {
        $value = $this->int($key, $default);
        if (null !== $value && $value < 0) {
            $this->fail($key, 'ne peut pas être négatif');
        }

        return $value;
    }

    /** @return array<string, mixed> objet JSON { clé: valeur } */
    public function map(string $key): array
    {
        $value = $this->data[$key] ?? [];
        if (!\is_array($value) || ([] !== $value && array_is_list($value))) {
            $this->fail($key, 'objet attendu');
        }

        return $value;
    }

    public function float(string $key, ?float $default = null): ?float
    {
        $value = $this->data[$key] ?? $default;
        if (null === $value) {
            return null;
        }
        if (\is_string($value) && is_numeric(str_replace(',', '.', $value))) {
            $value = (float) str_replace(',', '.', $value);
        }
        if (\is_int($value) || \is_float($value)) {
            if (!is_finite((float) $value) || abs($value) > self::MAX_INT) {
                $this->fail($key, 'nombre trop grand');
            }

            return (float) $value;
        }
        $this->fail($key, 'nombre attendu');
    }

    /**
     * Position GPS { latitude, longitude }, ou null si absente.
     *
     * @return array{latitude: float, longitude: float}|null
     */
    public function position(string $key): ?array
    {
        if (null === ($this->data[$key] ?? null)) {
            return null;
        }
        $value = $this->map($key);
        $latitude = $value['latitude'] ?? null;
        $longitude = $value['longitude'] ?? null;
        if (!\is_int($latitude) && !\is_float($latitude) || !\is_int($longitude) && !\is_float($longitude)
            || abs($latitude) > 90 || abs($longitude) > 180 || !is_finite((float) $latitude) || !is_finite((float) $longitude)) {
            $this->fail($key, 'position GPS attendue : latitude de -90 à 90, longitude de -180 à 180');
        }

        return ['latitude' => (float) $latitude, 'longitude' => (float) $longitude];
    }

    /** Quantité (décimale) d'une ligne de document : au plus un million, la taille des colonnes en base. */
    public function quantity(string $key, ?float $default = null): ?float
    {
        $value = $this->float($key, $default);
        if (null !== $value && abs($value) > 1_000_000) {
            $this->fail($key, 'quantité trop grande (un million au plus)');
        }

        return $value;
    }

    public function bool(string $key, ?bool $default = null): ?bool
    {
        $value = $this->data[$key] ?? $default;
        if (null === $value || \is_bool($value)) {
            return $value;
        }
        $this->fail($key, 'vrai ou faux attendu');
    }

    public function date(string $key): ?\DateTimeImmutable
    {
        $value = $this->data[$key] ?? null;
        if (null === $value || '' === $value) {
            return null;
        }
        $date = \is_string($value) && 1 === preg_match('/^\d{4}-\d{2}-\d{2}$/D', $value) ? \DateTimeImmutable::createFromFormat('!Y-m-d', $value) : false;
        if (false === $date || $date->format('Y-m-d') !== $value) {
            $this->fail($key, 'date au format AAAA-MM-JJ attendue');
        }
        if (!self::plausible($date)) {
            $this->fail($key, sprintf('date entre %d et %d attendue', self::MIN_YEAR, (int) date('Y') + 2));
        }

        return $date;
    }

    /** Date vraisemblable pour un établissement : ni avant 2000, ni plus de deux ans dans le futur. */
    public static function plausible(\DateTimeImmutable $date): bool
    {
        return (int) $date->format('Y') >= self::MIN_YEAR && $date <= new \DateTimeImmutable('+2 years');
    }

    /** Heure « HH:MM » → minutes depuis minuit. */
    public function time(string $key): int
    {
        $value = $this->data[$key] ?? null;
        if (!\is_string($value) || !preg_match('/^([01]?\d|2[0-3])[:hH]([0-5]\d)$/', trim($value), $m)) {
            $this->fail($key, 'heure au format HH:MM attendue');
        }

        return (int) $m[1] * 60 + (int) $m[2];
    }

    /** @return list<array{float, float}> points [x, y] */
    public function points(string $key): array
    {
        $value = $this->data[$key] ?? [];
        $number = static fn (mixed $v): bool => \is_int($v) || (\is_float($v) && is_finite($v));
        if (!\is_array($value) || !array_is_list($value) || [] !== array_filter($value, static fn ($p) => !\is_array($p) || !$number($p[0] ?? null) || !$number($p[1] ?? null))) {
            $this->fail($key, 'liste de points [x, y] attendue');
        }

        return array_map(static fn (array $p) => [(float) $p[0], (float) $p[1]], $value);
    }

    /** @return list<int> */
    public function ints(string $key): array
    {
        $value = $this->data[$key] ?? [];
        if (!\is_array($value) || !array_is_list($value) || [] !== array_filter($value, static fn ($v) => !\is_int($v))) {
            $this->fail($key, 'liste de nombres attendue');
        }

        return $value;
    }

    /** @return list<string> */
    public function strings(string $key): array
    {
        $value = $this->data[$key] ?? [];
        if (!\is_array($value) || !array_is_list($value) || [] !== array_filter($value, static fn ($v) => !\is_string($v))) {
            $this->fail($key, 'liste de textes attendue');
        }

        return $value;
    }

    /** @return list<self> */
    public function list(string $key): array
    {
        $value = $this->data[$key] ?? [];
        if (!\is_array($value) || !array_is_list($value)) {
            $this->fail($key, 'liste attendue');
        }

        return array_map(function ($item) use ($key): self {
            if (!\is_array($item)) {
                $this->fail($key, 'liste d\'objets attendue');
            }

            return new self($item);
        }, $value);
    }

    private function fail(string $key, string $expected): never
    {
        throw new BusinessRuleException([sprintf('Champ « %s » : %s.', $key, $expected)]);
    }
}
