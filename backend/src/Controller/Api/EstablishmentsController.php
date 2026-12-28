<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\ApiToken;
use App\Entity\User;
use App\Enum\BusinessType;
use App\Exception\BusinessRuleException;
use App\Repository\UserRepository;
use App\Service\Onboarding\CafeOnboarding;
use App\Service\Onboarding\CatalogCopy;
use App\Service\Stats\DashboardStats;
use Doctrine\DBAL\LockMode;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\HttpKernel\Exception\NotFoundHttpException;
use Symfony\Component\Routing\Attribute\Route;

/**
 * Plusieurs établissements pour un même propriétaire : les ventes de chacun, en ajouter un, passer de l'un à l'autre.
 * Données, équipe et abonnement restent propres à chaque établissement (voir User::linkedTo).
 */
#[Route('/api/establishments')]
final class EstablishmentsController extends ApiController
{
    private const MAX = 10;

    /** { list: [{ id, name, businessType, businessTypeLabel, current, today, yesterday, month, readOnly, trial, planEndsOn }], total: { today, yesterday, month } } */
    #[Route('', methods: ['GET'])]
    public function list(UserRepository $users, DashboardStats $stats): JsonResponse
    {
        $rows = [];
        $total = ['today' => 0, 'yesterday' => 0, 'month' => 0];
        foreach ($users->establishments($this->owner()) as $account) {
            $cafe = $account->getCafe();
            \assert(null !== $cafe);
            $day = $cafe->businessDay();
            $sales = [
                'today' => $stats->revenue($cafe, $day, $day),
                'yesterday' => $stats->revenue($cafe, $day->modify('-1 day'), $day->modify('-1 day')),
                'month' => $stats->revenue($cafe, $day->modify('first day of this month'), $day),
            ];
            foreach ($sales as $key => $amount) {
                $total[$key] += $amount;
            }
            $rows[] = [
                'id' => $cafe->getId(), 'name' => $cafe->getName(), 'businessType' => $cafe->getBusinessType()->value, 'businessTypeLabel' => $cafe->getBusinessType()->label(),
                'current' => $cafe === $this->cafe(), ...$sales,
                'readOnly' => $cafe->isReadOnly(), 'trial' => $cafe->isPlanActive() && $cafe->isPlanTrial(), 'planEndsOn' => $cafe->getPlanEndsOn()?->format('Y-m-d'),
            ];
        }

        return $this->json(['list' => $rows, 'total' => $total]);
    }

    /** { name, businessType, copyFrom? } → { id, token, expiresAt } : ouvre l'établissement et y entre. copyFrom : établissement dont on reprend la carte. */
    #[Route('', methods: ['POST'])]
    public function create(Request $request, UserRepository $users, CafeOnboarding $onboarding, CatalogCopy $copy): JsonResponse
    {
        $owner = $this->owner();
        $in = Payload::fromRequest($request);
        $name = trim($in->requiredString('name', 120));
        $type = BusinessType::tryFrom((string) $in->string('businessType')) ?? throw new BusinessRuleException(['Choisissez votre activité.']);
        if ($this->cafe()->isReadOnly()) {
            throw new BusinessRuleException(['Choisissez d\'abord une formule pour cet établissement, dans Réglages > Abonnement.']);
        }

        return $this->em->wrapInTransaction(function () use ($owner, $in, $name, $type, $users, $onboarding, $copy): JsonResponse {
            // Un double appui ne crée pas deux établissements
            $this->em->lock($owner->getMain(), LockMode::PESSIMISTIC_WRITE);
            $mine = $users->establishments($owner);
            if (\count($mine) >= self::MAX) {
                throw new BusinessRuleException([sprintf('Un compte va jusqu\'à %d établissements. Contactez Mhasbi pour en ouvrir davantage.', self::MAX)]);
            }
            $model = null;
            foreach ($mine as $account) {
                $cafe = $account->getCafe();
                if (null !== $cafe && mb_strtolower($cafe->getName()) === mb_strtolower($name)) {
                    throw new BusinessRuleException([sprintf('Vous avez déjà un établissement « %s » : donnez un autre nom, par exemple avec la ville.', $cafe->getName())]);
                }
                if (null !== $cafe && $cafe->getId() === $in->int('copyFrom')) {
                    $model = $cafe;
                }
            }
            if (null !== $in->int('copyFrom') && (null === $model || $model->getBusinessType() !== $type)) {
                throw new BusinessRuleException(['On reprend les articles d\'un de vos établissements de la même activité.']);
            }

            return $this->enter($onboarding->addFor($owner, $name, $type, $copy, $model), 201);
        });
    }

    /** Entrer dans un autre de ses établissements : → { id, token, expiresAt }. L'ancien jeton reste valable jusqu'à sa déconnexion. */
    #[Route('/{id}/enter', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function switchTo(int $id, UserRepository $users): JsonResponse
    {
        foreach ($users->establishments($this->owner()) as $account) {
            if ($account->isActive() && $account->getCafe()?->getId() === $id) {
                return $this->enter($account);
            }
        }
        throw new NotFoundHttpException();
    }

    private function enter(User $account, int $status = 200): JsonResponse
    {
        [$token, $plain] = ApiToken::issue($account);
        $this->em->persist($token);
        $this->em->flush();

        return $this->json(['id' => $account->getCafe()?->getId(), 'token' => $plain, 'expiresAt' => $token->getExpiresAt()->format(\DATE_ATOM)], $status);
    }

    private function owner(): User
    {
        $this->denyAccessUnlessGranted('ROLE_OWNER');
        $user = $this->getUser();
        \assert($user instanceof User);

        return $user;
    }
}
