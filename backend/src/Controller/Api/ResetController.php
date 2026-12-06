<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Exception\BusinessRuleException;
use App\Service\Reset\DataReset;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\Routing\Attribute\Route;

/**
 * Remise à zéro, réservée au propriétaire, confirmée en recopiant le mot « EFFACER ».
 * { scope: "day", date? } ou { scope: "all", keepCatalog: bool }.
 */
final class ResetController extends ApiController
{
    public const CONFIRMATION = 'EFFACER';

    #[Route('/api/settings/reset', methods: ['POST'])]
    public function reset(Request $request, DataReset $reset): JsonResponse
    {
        $this->denyAccessUnlessGranted('ROLE_OWNER');
        $in = Payload::fromRequest($request);
        if (self::CONFIRMATION !== mb_strtoupper(trim((string) $in->string('confirm')))) {
            throw new BusinessRuleException([sprintf('Pour confirmer, écrivez %s.', self::CONFIRMATION)]);
        }
        $cafe = $this->cafe();

        return match ($in->string('scope')) {
            'day' => $this->json(['scope' => 'day', 'deleted' => $reset->day($cafe, $in->date('date') ?? new \DateTimeImmutable('today'))]),
            'all' => (function () use ($reset, $cafe, $in): JsonResponse {
                $reset->all($cafe, (bool) ($in->has('keepCatalog') ? $in->bool('keepCatalog') : true));

                return $this->json(['scope' => 'all']);
            })(),
            default => throw new BusinessRuleException(['Choisissez : la journée (day) ou toute la base (all).']),
        };
    }
}
