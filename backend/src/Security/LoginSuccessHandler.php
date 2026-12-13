<?php

namespace App\Security;

use App\Entity\ApiToken;
use App\Entity\User;
use Doctrine\ORM\EntityManagerInterface;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\HttpFoundation\Response;
use Symfony\Component\Security\Core\Authentication\Token\TokenInterface;
use Symfony\Component\Security\Http\Authentication\AuthenticationSuccessHandlerInterface;

/**
 * Après une connexion réussie, remet un jeton d'accès à l'application mobile.
 */
final class LoginSuccessHandler implements AuthenticationSuccessHandlerInterface
{
    public function __construct(private readonly EntityManagerInterface $em)
    {
    }

    public function onAuthenticationSuccess(Request $request, TokenInterface $token): Response
    {
        $user = $token->getUser();
        \assert($user instanceof User);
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
}
