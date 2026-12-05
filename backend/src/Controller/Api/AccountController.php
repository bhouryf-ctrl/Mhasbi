<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Enum\ValuationMethod;
use App\Exception\BusinessRuleException;
use Endroid\QrCode\Builder\Builder;
use Endroid\QrCode\Writer\PngWriter;
use Symfony\Component\DependencyInjection\Attribute\Autowire;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\HttpFoundation\Response;
use Symfony\Component\Routing\Attribute\Route;

/**
 * Compte du café : paramètres et QR code du menu.
 */
#[Route('/api')]
final class AccountController extends ApiController
{
    #[Route('/me', methods: ['GET'])]
    public function me(#[Autowire(env: 'PUBLIC_BASE_URL')] string $baseUrl): JsonResponse
    {
        $cafe = $this->cafe();

        return $this->json([
            'email' => $this->getUser()->getUserIdentifier(),
            'cafe' => $cafe->getName(),
            'businessType' => $cafe->getBusinessType()->value,
            'businessTypeLabel' => $cafe->getBusinessType()->label(),
            'transformsProducts' => $cafe->getBusinessType()->transformsProducts(),
            'menuUrl' => $this->menuUrl($baseUrl),
            ...$this->settings(),
        ]);
    }

    /** Méthode de valorisation : { valuationMethod: fifo | wavg | lifo } */
    #[Route('/settings', methods: ['PATCH'])]
    public function updateSettings(Request $request): JsonResponse
    {
        $in = Payload::fromRequest($request);
        if ($in->has('valuationMethod')) {
            $method = ValuationMethod::tryFrom((string) $in->string('valuationMethod'))
                ?? throw new BusinessRuleException(['Méthode attendue : fifo (PEPS), wavg (CMUP) ou lifo (DEPS).']);
            $this->cafe()->setValuationMethod($method);
        }
        $this->em->flush();

        return $this->json($this->settings());
    }

    /** QR code du menu, à imprimer : il ne change jamais, seul le contenu du menu change. */
    #[Route('/menu/qr', methods: ['GET'])]
    public function qr(#[Autowire(env: 'PUBLIC_BASE_URL')] string $baseUrl): Response
    {
        $png = (new Builder(writer: new PngWriter(), data: $this->menuUrl($baseUrl), size: 600, margin: 20))->build();

        return new Response($png->getString(), 200, [
            'Content-Type' => 'image/png',
            'Content-Disposition' => 'attachment; filename="menu-qr.png"',
        ]);
    }

    /** @return array<string, mixed> */
    private function settings(): array
    {
        $method = $this->cafe()->getValuationMethod();

        return [
            'valuationMethod' => $method->value,
            'valuationMethodLabel' => $method->label(),
            'valuationWarning' => $method->isAllowedForOfficialAccounts()
                ? null
                : 'DEPS sert à l\'analyse de gestion : ces chiffres ne doivent pas servir à la comptabilité officielle.',
        ];
    }

    private function menuUrl(string $baseUrl): string
    {
        return rtrim($baseUrl, '/').$this->generateUrl('public_menu', ['token' => $this->cafe()->getMenuToken()]);
    }
}
