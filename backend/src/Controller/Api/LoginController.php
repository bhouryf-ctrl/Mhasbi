<?php

namespace App\Controller\Api;

use Symfony\Component\HttpKernel\Exception\BadRequestHttpException;
use Symfony\Component\Routing\Attribute\Route;

final class LoginController
{
    /**
     * Connexion de l'application mobile : { email, password } → { token, expiresAt }.
     * Traitée par le pare-feu (json_login) ; on n'arrive ici que si la requête n'est pas du JSON.
     */
    #[Route('/api/login', name: 'api_login', methods: ['POST'])]
    public function login(): never
    {
        throw new BadRequestHttpException(self::FORMAT);
    }

    public const FORMAT = 'Envoyez l\'e-mail et le mot de passe en JSON : { "email": "…", "password": "…" }.';
}
