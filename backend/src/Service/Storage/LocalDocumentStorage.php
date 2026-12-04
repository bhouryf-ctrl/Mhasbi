<?php

namespace App\Service\Storage;

use Symfony\Component\Uid\Uuid;

/**
 * Stockage sur disque local, pour le développement et les tests.
 */
final class LocalDocumentStorage implements DocumentStorage
{
    public function __construct(private readonly string $directory)
    {
    }

    public function store(int $cafeId, string $sourcePath, string $extension): string
    {
        $extension = strtolower(preg_replace('/[^a-z0-9]/i', '', $extension) ?: 'bin');
        $key = sprintf('%d/%s.%s', $cafeId, Uuid::v7()->toRfc4122(), $extension);
        $target = $this->path($key);
        if (!is_dir(\dirname($target)) && !mkdir(\dirname($target), 0o750, true) && !is_dir(\dirname($target))) {
            throw new \RuntimeException('Impossible de créer le dossier de stockage.');
        }
        if (!copy($sourcePath, $target)) {
            throw new \RuntimeException('Impossible d\'enregistrer l\'image.');
        }

        return $key;
    }

    public function read(string $key): string
    {
        $content = file_get_contents($this->path($key));
        if (false === $content) {
            throw new \RuntimeException('Image introuvable.');
        }

        return $content;
    }

    public function delete(string $key): void
    {
        $path = $this->path($key);
        if (is_file($path)) {
            unlink($path);
        }
    }

    public function size(string $key): int
    {
        $path = $this->path($key);

        return is_file($path) ? (int) filesize($path) : 0;
    }

    private function path(string $key): string
    {
        if (!preg_match('#^\d+/[0-9a-f-]{36}\.[a-z0-9]+$#', $key)) {
            throw new \InvalidArgumentException('Clé de stockage invalide.');
        }

        return $this->directory.'/'.$key;
    }
}
