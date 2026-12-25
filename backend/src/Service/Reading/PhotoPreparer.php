<?php

namespace App\Service\Reading;

/**
 * Prépare une photo avant de l'envoyer au service de lecture : remise à l'endroit (les téléphones notent
 * l'orientation à part) et réduite quand elle est trop grande. Le service refuse les images de plus de 10 Mo
 * une fois encodées et ne lit pas plus fin que 2576 px : au-delà, l'envoi coûte sans rien apporter.
 * La photo d'origine reste intacte sur le disque.
 */
final class PhotoPreparer
{
    public const MAX_SIDE = 2576;
    /** Limite du service : 10 Mo encodés en base64, soit 7,5 Mo de fichier (7 par sécurité) */
    public const MAX_BYTES = 7 * 1024 * 1024;
    private const SERVICE_MAX_SIDE = 8000;
    /** Au-delà, l'ouvrir dépasserait la mémoire du serveur */
    private const MAX_PIXELS = 36_000_000;

    /** @return array{string, string} contenu et type de l'image à envoyer */
    public static function prepare(string $bytes, string $type): array
    {
        $size = @getimagesizefromstring($bytes);
        if (false === $size) {
            return [$bytes, $type]; // le service dira lui-même si elle est lisible
        }
        [$width, $height] = $size;
        $turn = 'image/jpeg' === $type ? self::rotation($bytes) : 0;
        if (max($width, $height) <= self::MAX_SIDE && \strlen($bytes) <= self::MAX_BYTES && 0 === $turn) {
            return [$bytes, $type];
        }
        if ($width * $height > self::MAX_PIXELS) {
            if (\strlen($bytes) <= self::MAX_BYTES && max($width, $height) <= self::SERVICE_MAX_SIDE) {
                return [$bytes, $type];
            }
            throw new ReadingFailed('Photo trop grande : reprenez-la en qualité normale.');
        }
        $image = @imagecreatefromstring($bytes);
        if (false === $image) {
            return [$bytes, $type];
        }

        $ratio = min(1, self::MAX_SIDE / max($width, $height));
        $w = max(1, (int) round($width * $ratio));
        $h = max(1, (int) round($height * $ratio));
        $target = imagecreatetruecolor($w, $h);
        // Fond blanc sous les PNG transparents
        imagefill($target, 0, 0, (int) imagecolorallocate($target, 255, 255, 255));
        imagecopyresampled($target, $image, 0, 0, 0, 0, $w, $h, $width, $height);
        unset($image);
        if (0 !== $turn) {
            $target = imagerotate($target, $turn, 0) ?: $target;
        }
        ob_start();
        imagejpeg($target, null, 90);

        return [(string) ob_get_clean(), 'image/jpeg'];
    }

    /** Angle à appliquer (sens inverse des aiguilles d'une montre) d'après l'orientation notée par le téléphone. */
    private static function rotation(string $bytes): int
    {
        if (!\function_exists('exif_read_data')) {
            return 0;
        }
        $exif = @exif_read_data('data://image/jpeg;base64,'.base64_encode($bytes));

        return match ((int) ($exif['Orientation'] ?? 1)) {
            3 => 180,
            6 => 270,
            8 => 90,
            default => 0,
        };
    }
}
