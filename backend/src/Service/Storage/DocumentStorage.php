<?php

namespace App\Service\Storage;

/**
 * Stockage des images de documents. En production : stockage objet compatible S3 en Europe.
 * Les images ne sont jamais publiques, sauf les photos des articles montrés sur la carte (voir MenuPhotos).
 */
interface DocumentStorage
{
    /** Range le fichier et renvoie sa clé de stockage. */
    public function store(int $cafeId, string $sourcePath, string $extension): string;

    /** Contenu binaire d'une image. */
    public function read(string $key): string;

    public function delete(string $key): void;

    /** Taille en octets, pour mesurer l'espace utilisé par chaque café. */
    public function size(string $key): int;
}
