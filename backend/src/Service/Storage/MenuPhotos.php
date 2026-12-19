<?php

namespace App\Service\Storage;

use App\Entity\Article;
use Symfony\Contracts\Cache\CacheInterface;
use Symfony\Contracts\Cache\ItemInterface;

/**
 * Photos des articles montrées au client sur la carte de la table : réduites (480 px, JPEG)
 * pour s'afficher vite sur un téléphone, et gardées en cache pour ne pas les refaire à chaque visite.
 */
final class MenuPhotos
{
    public const MAX_SIDE = 480;

    public function __construct(private readonly DocumentStorage $storage, private readonly CacheInterface $cache)
    {
    }

    /** Version de la photo, à mettre dans son adresse : une nouvelle photo change l'adresse. */
    public static function version(Article $article): ?string
    {
        return null === $article->getPhoto() ? null : substr(sha1($article->getPhoto()), 0, 10);
    }

    /** JPEG réduit de la photo de l'article, ou null s'il n'en a pas (ou si elle est illisible). */
    public function thumbnail(Article $article): ?string
    {
        $key = $article->getPhoto();
        if (null === $key) {
            return null;
        }

        return $this->cache->get('menu_photo_'.sha1($key), function (ItemInterface $item) use ($key): ?string {
            $item->expiresAfter(30 * 86400);
            try {
                return self::shrink($this->storage->read($key));
            } catch (\Throwable) {
                $item->expiresAfter(300);

                return null;
            }
        });
    }

    private static function shrink(string $content): ?string
    {
        $source = @imagecreatefromstring($content);
        if (false === $source) {
            return null;
        }
        $width = imagesx($source);
        $height = imagesy($source);
        $ratio = min(1, self::MAX_SIDE / max($width, $height));
        $w = max(1, (int) round($width * $ratio));
        $h = max(1, (int) round($height * $ratio));
        $target = imagecreatetruecolor($w, $h);
        // Fond blanc sous les PNG transparents
        imagefill($target, 0, 0, (int) imagecolorallocate($target, 255, 255, 255));
        imagecopyresampled($target, $source, 0, 0, 0, 0, $w, $h, $width, $height);
        ob_start();
        imagejpeg($target, null, 80);

        return (string) ob_get_clean();
    }
}
