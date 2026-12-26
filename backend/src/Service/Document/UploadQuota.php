<?php

namespace App\Service\Document;

use App\Exception\BusinessRuleException;
use Symfony\Component\HttpFoundation\Response;
use Symfony\Component\HttpKernel\Exception\HttpException;
use Symfony\Component\RateLimiter\RateLimiterFactory;

/**
 * Plafond du jour par café pour les photos envoyées (et donc lues par l'IA) : protège la facture de lecture
 * et le disque contre les envois en masse, sans gêner un café normal (quelques factures et clôtures par jour).
 */
final class UploadQuota
{
    public const PAGES_PER_DAY = 150;
    public const MEGABYTES_PER_DAY = 400;

    public function __construct(
        private readonly RateLimiterFactory $documentPagesLimiter,
        private readonly RateLimiterFactory $documentMegabytesLimiter,
    ) {
    }

    public function reserve(int $cafeId, int $pages, int $bytes): void
    {
        $megabytes = max(1, (int) ceil($bytes / 1_048_576));
        $pagesLimiter = $this->documentPagesLimiter->create('cafe-'.$cafeId);
        $sizeLimiter = $this->documentMegabytesLimiter->create('cafe-'.$cafeId);
        if (!$pagesLimiter->consume($pages)->isAccepted() || !$sizeLimiter->consume($megabytes)->isAccepted()) {
            throw new HttpException(Response::HTTP_TOO_MANY_REQUESTS, sprintf('Limite du jour atteinte (%d photos ou %d Mo par établissement). Réessayez demain ou saisissez le document à la main.', self::PAGES_PER_DAY, self::MEGABYTES_PER_DAY));
        }
    }
}
