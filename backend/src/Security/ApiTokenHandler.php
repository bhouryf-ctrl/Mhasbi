<?php

namespace App\Security;

use App\Repository\ApiTokenRepository;
use Symfony\Component\Security\Core\Exception\BadCredentialsException;
use Symfony\Component\Security\Http\AccessToken\AccessTokenHandlerInterface;
use Symfony\Component\Security\Http\Authenticator\Passport\Badge\UserBadge;

/**
 * Authentifie l'application mobile par jeton « Authorization: Bearer … ».
 */
final class ApiTokenHandler implements AccessTokenHandlerInterface
{
    public function __construct(private readonly ApiTokenRepository $tokens)
    {
    }

    public function getUserBadgeFrom(#[\SensitiveParameter] string $accessToken): UserBadge
    {
        $token = $this->tokens->findOneBy(['tokenHash' => hash('sha256', $accessToken)]);
        if (null === $token || !$token->isValid() || !$token->getUser()->isActive()) {
            throw new BadCredentialsException('Jeton invalide ou expiré.');
        }

        return new UserBadge($token->getUser()->getUserIdentifier(), fn () => $token->getUser());
    }
}
