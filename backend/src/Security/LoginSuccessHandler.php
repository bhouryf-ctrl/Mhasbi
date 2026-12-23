<?php

namespace App\Security;

use App\Entity\ApiToken;
use App\Entity\User;
use Doctrine\ORM\EntityManagerInterface;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\HttpFoundation\Response;
use Symfony\Component\Security\Core\Authentication\Token\TokenInterface;
use Symfony\Component\RateLimiter\RateLimiterFactory;
use Symfony\Component\Security\Http\Authentication\AuthenticationSuccessHandlerInterface;

/**
 * Après une connexion réussie, remet un jeton d'accès à l'application mobile.
 */
final class LoginSuccessHandler implements AuthenticationSuccessHandlerInterface
{
    public function __construct(private readonly EntityManagerInterface $em, private readonly RateLimiterFactory $twoFactorLimiter)
    {
    }

    public function onAuthenticationSuccess(Request $request, TokenInterface $token): Response
    {
        $user = $token->getUser();
        \assert($user instanceof User);
        if ($user->hasTwoFactor() && null !== ($refused = $this->checkCode($request, $user))) {
            return $refused;
        }
        // Ménage : les jetons expirés ne servent plus à rien
        $this->em->createQuery('DELETE FROM '.ApiToken::class.' t WHERE t.expiresAt < :now')->setParameter('now', new \DateTimeImmutable())->execute();
        [$apiToken, $plain] = ApiToken::issue($user);
        $this->em->persist($apiToken);
        $this->em->flush();

        return new JsonResponse([
            'token' => $plain,
            'expiresAt' => $apiToken->getExpiresAt()->format(\DATE_ATOM),
            'cafe' => $user->getCafe()?->getName(),
        ]);
    }

    /** Double authentification : le mot de passe est juste, il faut encore le code à 6 chiffres. */
    private function checkCode(Request $request, User $user): ?Response
    {
        $body = json_decode($request->getContent(), true);
        $code = \is_array($body) && \is_scalar($body['code'] ?? null) ? trim((string) $body['code']) : '';
        if ('' === $code) {
            return new JsonResponse(['errors' => ['Entrez le code à 6 chiffres de votre application d\'authentification.'], 'twoFactor' => true], Response::HTTP_UNAUTHORIZED);
        }
        $limiter = $this->twoFactorLimiter->create('2fa-'.$user->getId());
        if (0 === $limiter->consume(0)->getRemainingTokens()) {
            return new JsonResponse(['errors' => ['Trop de codes faux. Réessayez dans 15 minutes.'], 'twoFactor' => true], Response::HTTP_TOO_MANY_REQUESTS);
        }
        $step = Totp::verify((string) $user->getTotpSecret(), $code, $user->getTotpLastStep());
        if (null === $step) {
            $limiter->consume(1);

            return new JsonResponse(['errors' => ['Code incorrect ou déjà utilisé. Entrez le code affiché maintenant.'], 'twoFactor' => true], Response::HTTP_UNAUTHORIZED);
        }
        $user->useTwoFactorStep($step);
        $limiter->reset();

        return null;
    }
}
