<?php

namespace App\EventSubscriber;

use App\Controller\Api\LoginController;
use App\Exception\BusinessRuleException;
use Symfony\Bundle\SecurityBundle\Security;
use Symfony\Component\Security\Core\Exception\AccessDeniedException;
use Symfony\Component\Security\Core\Exception\AuthenticationException;
use Symfony\Component\EventDispatcher\EventSubscriberInterface;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Response;
use Symfony\Component\HttpKernel\Event\ExceptionEvent;
use Symfony\Component\HttpKernel\Exception\HttpExceptionInterface;
use Symfony\Component\HttpKernel\KernelEvents;

/**
 * Sur /api, renvoie toutes les erreurs en JSON : { "errors": ["…"] }.
 */
final class ApiExceptionSubscriber implements EventSubscriberInterface
{
    public function __construct(private readonly Security $security)
    {
    }

    public static function getSubscribedEvents(): array
    {
        return [KernelEvents::EXCEPTION => ['onException', 10]];
    }

    public function onException(ExceptionEvent $event): void
    {
        if (!str_starts_with($event->getRequest()->getPathInfo(), '/api/')) {
            return;
        }
        $e = $event->getThrowable();

        // Refus du pare-feu : même format que les autres erreurs (sinon page HTML ou trace technique)
        if ($e instanceof AuthenticationException || ($e instanceof AccessDeniedException && null === $this->security->getUser())) {
            $event->setResponse(new JsonResponse(['errors' => ['Connexion requise.']], Response::HTTP_UNAUTHORIZED, ['WWW-Authenticate' => 'Bearer']));
        } elseif ($e instanceof AccessDeniedException) {
            $event->setResponse(new JsonResponse(['errors' => ['Accès refusé.']], Response::HTTP_FORBIDDEN));
        } elseif ($e instanceof HttpExceptionInterface && 400 === $e->getStatusCode() && '/api/login' === $event->getRequest()->getPathInfo()) {
            // Messages du pare-feu en anglais (« Invalid JSON. », « The key "email" must be a string. »)
            $event->setResponse(new JsonResponse(['errors' => [LoginController::FORMAT]], Response::HTTP_BAD_REQUEST));
        } elseif ($e instanceof \Symfony\Component\HttpFoundation\Exception\BadRequestException || $e->getPrevious() instanceof \Symfony\Component\HttpFoundation\Exception\BadRequestException) {
            // Paramètre d'adresse illisible (?page=abc) : message technique en anglais sinon
            $event->setResponse(new JsonResponse(['errors' => ['Paramètre invalide dans l\'adresse.']], Response::HTTP_BAD_REQUEST));
        } elseif ($e instanceof BusinessRuleException) {
            $event->setResponse(new JsonResponse(['errors' => $e->getErrors()], Response::HTTP_UNPROCESSABLE_ENTITY));
        } elseif ($e instanceof HttpExceptionInterface) {
            $message = match ($e->getStatusCode()) {
                404 => 'Introuvable.',
                401 => 'Connexion requise.',
                403 => 'Accès refusé.',
                405 => 'Action non disponible à cette adresse.',
                default => $e->getMessage() ?: 'Requête invalide.',
            };
            $event->setResponse(new JsonResponse(['errors' => [$message]], $e->getStatusCode(), $e->getHeaders()));
        }
    }
}
