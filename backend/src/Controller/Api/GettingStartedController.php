<?php

namespace App\Controller\Api;

use App\Entity\Article;
use App\Entity\CashClosure;
use App\Entity\User;
use App\Enum\AccountRole;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\Routing\Attribute\Route;

/**
 * « Pour bien démarrer » (propriétaire) : les premiers réglages qui manquent encore,
 * dans l'ordre où les faire. La carte disparaît de l'accueil quand tout est fait.
 */
final class GettingStartedController extends ApiController
{
    #[Route('/api/getting-started', methods: ['GET'])]
    public function steps(): JsonResponse
    {
        $cafe = $this->cafe();
        $user = $this->getUser();
        $name = $user instanceof User ? trim((string) $user->getName()) : '';
        $free = (int) $this->em->createQuery('SELECT COUNT(a.id) FROM App\Entity\Article a WHERE a.cafe = :cafe AND a.salePrice <= 0')
            ->setParameter('cafe', $cafe)->getSingleScalarResult();
        $articles = $this->em->getRepository(Article::class)->count(['cafe' => $cafe]);
        $team = \count(array_filter($this->em->getRepository(User::class)->findBy(['cafe' => $cafe]), static fn (User $u) => AccountRole::Owner !== $u->getRole()));
        $sold = null !== $this->em->getRepository(CashClosure::class)->findOneBy(['cafe' => $cafe]);

        $steps = [
            ['key' => 'name', 'title' => 'Votre prénom', 'done' => '' !== $name,
                'detail' => '' !== $name ? sprintf('Bonjour %s !', explode(' ', $name)[0]) : 'Pour que l\'application et Pastrami vous appellent par votre prénom.'],
            ['key' => 'prices', 'title' => 'Les prix de vos articles', 'done' => $articles > 0 && 0 === $free,
                'detail' => match (true) {
                    0 === $articles => 'Ajoutez ce que vous vendez, avec son prix.',
                    $free > 0 => sprintf('%d article(s) encore à 0 DT : mettez le vrai prix de vente.', $free),
                    default => 'Tous les articles ont un prix.',
                }],
            ['key' => 'salesMode', 'title' => 'Mode de vente', 'done' => null !== $cafe->getSalesMode(),
                'detail' => null !== $cafe->getSalesMode() ? 'Mode de vente choisi.' : ($cafe->managesTables() ? 'Caisse, commandes des tables ou comptage des ventes : choisissez-en un.' : 'Caisse ou comptage des ventes : choisissez-en un.')],
            ['key' => 'team', 'title' => 'Votre équipe', 'done' => $team > 0,
                'detail' => $team > 0 ? sprintf('%d compte(s) dans l\'équipe.', $team) : 'Créez les comptes du gérant et des employés.'],
            ['key' => 'firstSale', 'title' => 'Votre première journée', 'done' => $sold,
                'detail' => $sold ? 'Première journée enregistrée.' : 'Le soir, touchez « Clôture de la journée ».'],
        ];

        return $this->json(['steps' => $steps, 'done' => \count(array_filter($steps, static fn ($s) => $s['done'])), 'total' => \count($steps)]);
    }
}
