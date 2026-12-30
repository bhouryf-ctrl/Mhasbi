<?php

namespace App\Service\Reading;

use Psr\Log\LoggerInterface;

/**
 * Lecture gratuite d'abord, sur notre serveur ; une facture qu'elle ne sait pas lire (écriture à la main le plus
 * souvent) part ensuite à un service extérieur payant. Les tickets de caisse, imprimés, ne partent jamais.
 * Service en panne : ce que la lecture gratuite a trouvé reste, à compléter à la main.
 */
final class HandwritingReader implements DocumentReader, ReadsWithMenu
{
    /** En dessous, l'application demande de vérifier la valeur */
    private const SURE = 0.85;

    public function __construct(
        private readonly LocalDocumentReader $free,
        private readonly DocumentReader $paid,
        private readonly ?LoggerInterface $logger = null,
    ) {
    }

    public function readInvoice(array $images): InvoiceReading
    {
        $failure = null;
        try {
            $reading = $this->free->readInvoice($images);
        } catch (ReadingFailed $failure) {
            $reading = new InvoiceReading();
        }
        if (null === $failure && self::isEnough($reading)) {
            return $reading;
        }
        try {
            $better = $this->paid->readInvoice($images);
        } catch (ReadingFailed $e) {
            $this->logger?->warning('Lecture de l\'écriture à la main impossible : {reason}', ['reason' => $e->getMessage()]);

            return null === $failure ? $reading : throw $failure;
        }

        return $better == new InvoiceReading() ? $reading : $better;
    }

    public function readClosure(array $images): ClosureReading
    {
        return $this->free->readClosure($images);
    }

    public function readClosureWithMenu(array $images, array $menu): ClosureReading
    {
        return $this->free->readClosureWithMenu($images, $menu);
    }

    public function readIdCard(array $images): IdCardReading
    {
        return $this->free->readIdCard($images);
    }

    /** Un total, et au moins la moitié des lignes dont le calcul tombe juste. */
    private static function isEnough(InvoiceReading $r): bool
    {
        $sure = array_filter($r->lines, static fn (array $l) => $l['total']->confidence >= self::SURE);

        return null !== ($r->totalInclTax ?? $r->totalExclTax) && [] !== $r->lines && 2 * \count($sure) >= \count($r->lines);
    }
}
