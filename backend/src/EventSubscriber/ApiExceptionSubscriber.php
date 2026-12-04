<?php

namespace App\EventSubscriber;

use App\Exception\BusinessRuleException;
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

        if ($e instanceof BusinessRuleException) {
            $event->setResponse(new JsonResponse(['errors' => $e->getErrors()], Response::HTTP_UNPROCESSABLE_ENTITY));
        } elseif ($e instanceof HttpExceptionInterface) {
            $message = match ($e->getStatusCode()) {
                404 => 'Introuvable.',
                401 => 'Connexion requise.',
                403 => 'Accès refusé.',
                default => $e->getMessage() ?: 'Requête invalide.',
            };
            $event->setResponse(new JsonResponse(['errors' => [$message]], $e->getStatusCode(), $e->getHeaders()));
        }
    }
}
