<?php

namespace App\Security;

use App\Entity\User;
use Symfony\Component\Security\Core\Exception\CustomUserMessageAccountStatusException;
use Symfony\Component\Security\Core\User\UserCheckerInterface;
use Symfony\Component\Security\Core\User\UserInterface;

/**
 * Refuse la connexion d'un compte désactivé, avec un message clair (au lieu d'un jeton inutilisable).
 */
final class UserChecker implements UserCheckerInterface
{
    public const DISABLED = 'Votre accès a été retiré. Contactez le gérant.';

    public function checkPreAuth(UserInterface $user): void
    {
        if ($user instanceof User && !$user->isActive()) {
            throw new CustomUserMessageAccountStatusException(self::DISABLED);
        }
    }

    public function checkPostAuth(UserInterface $user): void
    {
    }
}
