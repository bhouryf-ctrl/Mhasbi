<?php

namespace App\Controller\Api;

use App\Exception\BusinessRuleException;
use App\Service\Document\UploadQuota;
use App\Service\Storage\DocumentStorage;
use Symfony\Component\HttpFoundation\File\UploadedFile;
use Symfony\Component\HttpFoundation\Request;

/**
 * Réception des photos d'un document (champ multipart « pages[] », dans l'ordre).
 */
trait DocumentUploads
{
    private const ALLOWED_TYPES = ['image/jpeg' => 'jpg', 'image/png' => 'png', 'image/webp' => 'webp', 'application/pdf' => 'pdf'];
    private const MAX_PAGE_SIZE = 15 * 1024 * 1024;
    private const MAX_PAGES = 100;

    private ?UploadQuota $uploadQuota = null;

    #[\Symfony\Contracts\Service\Attribute\Required]
    public function setUploadQuota(UploadQuota $quota): void
    {
        $this->uploadQuota = $quota;
    }

    /** @return list<string> clés de stockage */
    private function storePages(Request $request, DocumentStorage $storage, int $cafeId, int $max = self::MAX_PAGES): array
    {
        $files = $request->files->all('pages');
        if ([] === $files) {
            // Au-delà de la limite de PHP, la requête arrive vide : le corps envoyé n'était pourtant pas vide
            throw new BusinessRuleException([(int) $request->server->get('CONTENT_LENGTH', 0) > 1024
                ? 'Envoi trop lourd : 15 Mo au plus par photo. Reprenez la photo en qualité normale ou envoyez moins de pages à la fois.'
                : 'Ajoutez au moins une photo du document.']);
        }
        if (\count($files) > $max) {
            throw new BusinessRuleException([sprintf('%d pages au plus par envoi.', $max)]);
        }

        // Plafond du jour par café (photos lues par l'IA, place sur le disque)
        $bytes = array_sum(array_map(static fn ($f) => $f instanceof UploadedFile && $f->isValid() ? (int) $f->getSize() : 0, $files));
        $this->uploadQuota?->reserve($cafeId, \count($files), $bytes);

        $keys = [];
        foreach (array_values($files) as $n => $file) {
            if ($file instanceof UploadedFile && \in_array($file->getError(), [\UPLOAD_ERR_INI_SIZE, \UPLOAD_ERR_FORM_SIZE], true)) {
                throw new BusinessRuleException([sprintf('Page %d : fichier trop lourd (15 Mo au plus).', $n + 1)]);
            }
            if (!$file instanceof UploadedFile || !$file->isValid()) {
                throw new BusinessRuleException([sprintf('La page %d n\'a pas pu être reçue.', $n + 1)]);
            }
            $extension = self::ALLOWED_TYPES[$file->getMimeType()] ?? null;
            if (null === $extension) {
                throw new BusinessRuleException([sprintf('Page %d : format non accepté (photo JPEG, PNG, WebP ou PDF).', $n + 1)]);
            }
            if ($file->getSize() > self::MAX_PAGE_SIZE) {
                throw new BusinessRuleException([sprintf('Page %d : fichier trop lourd (15 Mo au plus).', $n + 1)]);
            }
            $keys[] = $storage->store($cafeId, $file->getPathname(), $extension);
        }

        return $keys;
    }
}
