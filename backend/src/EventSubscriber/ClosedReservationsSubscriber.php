<?php

namespace App\EventSubscriber;

use App\Exception\ReservationsNotOffered;
use Symfony\Component\EventDispatcher\EventSubscriberInterface;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Response;
use Symfony\Component\HttpKernel\Event\ExceptionEvent;
use Symfony\Component\HttpKernel\KernelEvents;
use Twig\Environment;

/** Un client ouvre un lien de réservation gardé ou imprimé : une phrase simple au lieu d'une erreur technique. */
final class ClosedReservationsSubscriber implements EventSubscriberInterface
{
    public function __construct(private readonly Environment $twig)
    {
    }

    public static function getSubscribedEvents(): array
    {
        // Avant la journalisation des erreurs (priorité 0) : ce n'en est pas une
        return [KernelEvents::EXCEPTION => ['onException', 20]];
    }

    public function onException(ExceptionEvent $event): void
    {
        $e = $event->getThrowable();
        if (!$e instanceof ReservationsNotOffered) {
            return;
        }
        $event->setResponse($event->getRequest()->isMethod('GET')
            ? new Response($this->twig->render('reservations/closed.html.twig', ['cafe' => $e->cafe]), Response::HTTP_GONE)
            : new JsonResponse(['errors' => [$e->getMessage()]], Response::HTTP_GONE));
    }
}
