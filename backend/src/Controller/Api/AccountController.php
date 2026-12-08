<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\User;
use App\Enum\AccountRole;
use App\Enum\ValuationMethod;
use App\Exception\BusinessRuleException;
use Endroid\QrCode\Builder\Builder;
use Endroid\QrCode\Writer\PngWriter;
use Symfony\Component\DependencyInjection\Attribute\Autowire;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\HttpFoundation\Response;
use Symfony\Component\PasswordHasher\Hasher\UserPasswordHasherInterface;
use Symfony\Component\Routing\Attribute\Route;

/**
 * Compte du café : paramètres et QR code du menu.
 */
#[Route('/api')]
final class AccountController extends ApiController
{
    #[Route('/me', methods: ['GET'])]
    public function me(
        #[Autowire(env: 'PUBLIC_BASE_URL')] string $baseUrl,
        #[Autowire(env: 'ANTHROPIC_API_KEY')] #[\SensitiveParameter] string $readerKey,
    ): JsonResponse
    {
        $cafe = $this->cafe();
        $user = $this->user();
        $role = $user->getRole();

        return $this->json([
            'email' => $user->getUserIdentifier(),
            'name' => $user->getName(),
            'displayName' => $user->getDisplayName(),
            'role' => $role?->value,
            'roleLabel' => $role?->label(),
            'employeeId' => $user->getEmployee()?->getId(),
            'eveningSummary' => $user->wantsEveningSummary(),
            'cafe' => $cafe->getName(),
            'businessType' => $cafe->getBusinessType()->value,
            'businessTypeLabel' => $cafe->getBusinessType()->label(),
            'transformsProducts' => $cafe->getBusinessType()->transformsProducts(),
            'menuUrl' => $this->menuUrl($baseUrl),
            // Lecture automatique des photos disponible ? Sinon l'application prévient : saisie à la main
            'autoReading' => '' !== trim($readerKey),
            // Extension « Comptage des ventes » : ce compte peut-il compter ?
            'canCountSales' => $cafe->allowsSalesCount($user),
            ...$this->settings(),
        ]);
    }

    /**
     * Mon compte : { name?, eveningSummary?, currentPassword + newPassword? }.
     * Le résumé du soir est réservé au propriétaire et au gérant.
     */
    #[Route('/me', methods: ['PATCH'])]
    public function updateMe(Request $request, UserPasswordHasherInterface $hasher): JsonResponse
    {
        $user = $this->user();
        $in = Payload::fromRequest($request);
        if ($in->has('name')) {
            $user->setName($in->string('name', null, 80));
        }
        if ($in->has('eveningSummary')) {
            if (AccountRole::Employee === $user->getRole()) {
                throw new BusinessRuleException(['Le résumé du soir est réservé au propriétaire et au gérant.']);
            }
            $user->setEveningSummary((bool) $in->bool('eveningSummary'));
        }
        if ($in->has('newPassword')) {
            if (!$hasher->isPasswordValid($user, (string) $in->string('currentPassword', '', 4096))) {
                throw new BusinessRuleException(['Mot de passe actuel incorrect.']);
            }
            $password = (string) $in->string('newPassword', '', 4096);
            if (mb_strlen($password) < RegistrationController::MIN_PASSWORD_LENGTH) {
                throw new BusinessRuleException([sprintf('Le nouveau mot de passe doit faire au moins %d caractères.', RegistrationController::MIN_PASSWORD_LENGTH)]);
            }
            $user->setPassword($hasher->hashPassword($user, $password));
        }
        $this->em->flush();

        return $this->forward(self::class.'::me');
    }

    /**
     * Méthode de valorisation : { valuationMethod: fifo | wavg | lifo } ;
     * extension Comptage des ventes : { salesCountEnabled, salesCountAccountIds: [comptes du gérant ou des employés] }.
     */
    #[Route('/settings', methods: ['PATCH'])]
    public function updateSettings(Request $request): JsonResponse
    {
        $in = Payload::fromRequest($request);
        if ($in->has('valuationMethod')) {
            $method = ValuationMethod::tryFrom((string) $in->string('valuationMethod'))
                ?? throw new BusinessRuleException(['Méthode attendue : fifo (PEPS), wavg (CMUP) ou lifo (DEPS).']);
            $this->cafe()->setValuationMethod($method);
        }
        if ($in->has('salesCountEnabled') || $in->has('salesCountAccountIds')) {
            $cafe = $this->cafe();
            $ids = $in->has('salesCountAccountIds') ? $in->ints('salesCountAccountIds') : $cafe->getSalesCountAccounts();
            foreach ($ids as $id) {
                $account = $this->em->getRepository(User::class)->find($id);
                if (null === $account || $account->getCafe() !== $cafe) {
                    throw new BusinessRuleException(['Compte introuvable.']);
                }
            }
            $cafe->setSalesCount((bool) ($in->has('salesCountEnabled') ? $in->bool('salesCountEnabled') : $cafe->isSalesCountEnabled()), $ids);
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
            'salesCountEnabled' => $this->cafe()->isSalesCountEnabled(),
            'salesCountAccountIds' => $this->cafe()->getSalesCountAccounts(),
        ];
    }

    private function user(): User
    {
        $user = $this->getUser();
        \assert($user instanceof User);

        return $user;
    }

    private function menuUrl(string $baseUrl): string
    {
        return rtrim($baseUrl, '/').$this->generateUrl('public_menu', ['token' => $this->cafe()->getMenuToken()]);
    }
}
