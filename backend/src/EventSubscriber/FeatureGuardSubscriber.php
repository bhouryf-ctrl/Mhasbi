<?php

namespace App\EventSubscriber;

use App\Entity\User;
use App\Enum\Feature;
use Symfony\Bundle\SecurityBundle\Security;
use Symfony\Component\EventDispatcher\EventSubscriberInterface;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Response;
use Symfony\Component\HttpKernel\Event\RequestEvent;
use Symfony\Component\HttpKernel\KernelEvents;

/**
 * Ferme les adresses de l'API d'une fonctionnalité que l'éditeur n'a pas ouverte à l'établissement ou qui n'existe pas pour son activité,
 * et tout sauf « Mon compte » tant que le mot de passe provisoire n'est pas changé.
 * Refuse aussi toute saisie quand la formule est finie depuis plus de 15 jours (consultation seule).
 * Passe après le pare-feu (priorité 8) : l'utilisateur est déjà connu.
 */
final class FeatureGuardSubscriber implements EventSubscriberInterface
{
    /** Écritures permises en consultation seule : payer, gérer son compte, couper un accès, se déconnecter */
    private const ALWAYS_WRITABLE = '#^/api/(login|logout|register|me|push|subscription|establishments|accounts/\d+)(/|$)#';

    public function __construct(private readonly Security $security, private readonly \App\Service\Billing\Subscriptions $subscriptions)
    {
    }

    public static function getSubscribedEvents(): array
    {
        return [KernelEvents::REQUEST => ['onRequest', 7]];
    }

    public function onRequest(RequestEvent $event): void
    {
        // Adresse décodée, comme la lit le routeur : sinon « /api/%74reasury » passerait le contrôle
        // tout en ouvrant la trésorerie
        $path = rawurldecode($event->getRequest()->getPathInfo());
        if (!$event->isMainRequest() || !str_starts_with($path, '/api/')) {
            return;
        }
        $feature = Feature::forPath($path);
        $user = $this->security->getUser();
        // Mot de passe provisoire : seul « Mon compte » reste ouvert, le temps d'en choisir un
        if ($user instanceof User && $user->mustChangePassword() && !\in_array($path, ['/api/me', '/api/logout'], true)) {
            $event->setResponse(new JsonResponse(['errors' => ['Choisissez d\'abord votre mot de passe personnel.']], Response::HTTP_FORBIDDEN));

            return;
        }
        $cafe = $user instanceof User ? $user->getCafe() : null;
        if (null !== $cafe && !$event->getRequest()->isMethodSafe() && $cafe->isReadOnly() && 1 !== preg_match(self::ALWAYS_WRITABLE, $path)) {
            $event->setResponse(new JsonResponse(['errors' => ['L\'abonnement est terminé : vos données restent visibles, mais on ne peut plus rien saisir. Le propriétaire peut choisir une formule dans Réglages > Abonnement.']], Response::HTTP_FORBIDDEN));

            return;
        }
        // L'argent du mois : le gérant seulement si le propriétaire le veut
        if (null !== $cafe && $user instanceof User && (preg_match('#^/api/(reports/month|treasury|fiscal|exports/accounting|exports/ledger|accounting/ledger)(/|$)#', $path) || preg_match('#^/api/analytics/(?!stock-import$)#', $path)) && !$cafe->showsMoneyTo($user)) {
            $event->setResponse(new JsonResponse(['errors' => ['Le propriétaire n\'a pas ouvert l\'argent du mois au gérant (Réglages > Équipe et accès).']], Response::HTTP_FORBIDDEN));

            return;
        }
        if (null === $feature || null === $cafe || $cafe->hasFeature($feature)) {
            return;
        }
        // Fonction qui n'existe pas pour cette activité : aucune formule ne l'ouvrirait, on n'en conseille pas
        if (!$feature->existsFor($cafe->getBusinessType())) {
            $event->setResponse(new JsonResponse(['errors' => [$feature->notForActivity()]], Response::HTTP_FORBIDDEN));

            return;
        }
        // Les tables servent aussi aux réservations et se préparent dans tous les modes de vente
        if (Feature::ExpressOrder === $feature && 1 === preg_match('#^/api/tables(/|$)#', $path) && $cafe->managesTables()) {
            return;
        }
        // Hors formule : le propriétaire peut changer de formule ; fermée par l'éditeur : seul Mhasbi peut l'ouvrir
        $plan = $cafe->isClosedByEditor($feature) ? null : $this->subscriptions->cheapestPlanFor($feature, $cafe);
        $message = null === $plan
            ? sprintf('« %s » n\'est pas activé pour votre établissement. Contactez Mhasbi pour l\'ouvrir.', $feature->label($cafe->getBusinessType()))
            : sprintf('« %s » est compris dans la formule %s. Le propriétaire peut la choisir dans Réglages > Abonnement.', $feature->label($cafe->getBusinessType()), $plan->getName());
        $event->setResponse(new JsonResponse(['errors' => [$message]], Response::HTTP_FORBIDDEN));
    }
}
