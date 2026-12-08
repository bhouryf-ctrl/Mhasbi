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

    public function string(string $key, ?string $default = null, int $maxLength = 255): ?string
    {
        $value = $this->data[$key] ?? $default;
        if (null === $value) {
            return null;
        }
        if (!\is_string($value) && !\is_int($value)) {
            $this->fail($key, 'texte attendu');
        }
        $value = trim((string) $value);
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
        if (\is_int($value)) {
            return $value;
        }
        if (\is_string($value) && preg_match('/^-?\d+$/', $value)) {
            return (int) $value;
        }
        $this->fail($key, 'nombre entier attendu');
    }

    public function float(string $key, ?float $default = null): ?float
    {
        $value = $this->data[$key] ?? $default;
        if (null === $value) {
            return null;
        }
        if (\is_int($value) || \is_float($value)) {
            return (float) $value;
        }
        if (\is_string($value) && is_numeric(str_replace(',', '.', $value))) {
            return (float) str_replace(',', '.', $value);
        }
        $this->fail($key, 'nombre attendu');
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
        $date = \is_string($value) ? \DateTimeImmutable::createFromFormat('!Y-m-d', $value) : false;
        if (false === $date || $date->format('Y-m-d') !== $value) {
            $this->fail($key, 'date au format AAAA-MM-JJ attendue');
        }

        return $date;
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
