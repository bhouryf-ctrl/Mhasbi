<?php

namespace App\Tests\Unit\Reading;

use App\Service\Reading\PhotoPreparer;
use PHPUnit\Framework\TestCase;

final class PhotoPreparerTest extends TestCase
{
    private static function jpeg(int $width, int $height): string
    {
        $image = imagecreatetruecolor($width, $height);
        ob_start();
        imagejpeg($image, null, 80);

        return (string) ob_get_clean();
    }

    public function testNormalPhotoIsSentUntouched(): void
    {
        $photo = self::jpeg(1200, 1600);

        self::assertSame([$photo, 'image/jpeg'], PhotoPreparer::prepare($photo, 'image/jpeg'));
    }

    public function testLargePhotoIsReducedWithoutBeingDeformed(): void
    {
        [$photo, $type] = PhotoPreparer::prepare(self::jpeg(4000, 3000), 'image/jpeg');

        self::assertSame('image/jpeg', $type);
        self::assertSame([PhotoPreparer::MAX_SIDE, 1932], \array_slice(getimagesizefromstring($photo), 0, 2));
    }

    public function testPhotoTakenSidewaysIsTurnedUpright(): void
    {
        // Orientation 6 (téléphone tenu debout), notée dans l'en-tête EXIF
        $exif = "Exif\0\0II*\0\x08\0\0\0\x01\0\x12\x01\x03\0\x01\0\0\0\x06\0\0\0\0\0\0\0";
        $photo = self::jpeg(400, 300);
        $photo = substr($photo, 0, 2)."\xFF\xE1".pack('n', \strlen($exif) + 2).$exif.substr($photo, 2);

        [$upright] = PhotoPreparer::prepare($photo, 'image/jpeg');

        self::assertSame([300, 400], \array_slice(getimagesizefromstring($upright), 0, 2));
    }
}
