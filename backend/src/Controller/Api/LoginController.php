<?php

namespace App\Controller\Api;

use Symfony\Component\Routing\Attribute\Route;

final class LoginController
{
    /**
     * Connexion de l'application mobile : { email, password } → { token, expiresAt }.
     * Traitée par le pare-feu (json_login) avant d'atteindre ce contrôleur.
     */
    #[Route('/api/login', name: 'api_login', methods: ['POST'])]
    public function login(): never
    {
        throw new \LogicException('Intercepté par le pare-feu.');
    }
}
