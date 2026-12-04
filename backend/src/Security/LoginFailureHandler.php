<?php

namespace App\Security;

use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\HttpFoundation\Response;
use Symfony\Component\Security\Core\Exception\AuthenticationException;
use Symfony\Component\Security\Core\Exception\TooManyLoginAttemptsAuthenticationException;
use Symfony\Component\Security\Http\Authentication\AuthenticationFailureHandlerInterface;

final class LoginFailureHandler implements AuthenticationFailureHandlerInterface
{
    public function onAuthenticationFailure(Request $request, AuthenticationException $exception): Response
    {
        $message = $exception instanceof TooManyLoginAttemptsAuthenticationException
            ? 'Trop de tentatives. Réessayez dans quelques minutes.'
            : 'E-mail ou mot de passe incorrect.';

        return new JsonResponse(['errors' => [$message]], Response::HTTP_UNAUTHORIZED);
    }
}
