<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\Cafe;
use App\Entity\User;
use App\Enum\AccountRole;
use App\Enum\Feature;
use App\Exception\BusinessRuleException;
use Doctrine\ORM\EntityManagerInterface;
use Symfony\Bundle\FrameworkBundle\Controller\AbstractController;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\HttpKernel\Exception\NotFoundHttpException;
use Symfony\Component\Routing\Attribute\Route;

/**
 * Back-office de l'éditeur (ROLE_ADMIN, voir security.yaml) : la liste des établissements
 * et, pour chacun, les fonctionnalités ouvertes.
 */
#[Route('/api/admin')]
final class AdminController extends AbstractController
{
    public function __construct(private readonly EntityManagerInterface $em)
    {
    }

    /** { features: [{key, label, description}], cafes: [{id, name, businessType, owner, accounts, createdAt, features: {key: bool}}] } */
    #[Route('/cafes', methods: ['GET'])]
    public function cafes(): JsonResponse
    {
        $accounts = [];
        $owners = [];
        foreach ($this->em->getRepository(User::class)->findAll() as $user) {
            $id = $user->getCafe()?->getId();
            if (null === $id) {
                continue;
            }
            $accounts[$id] = ($accounts[$id] ?? 0) + 1;
            if (AccountRole::Owner === $user->getRole()) {
                $owners[$id] ??= $user->getUserIdentifier();
            }
        }
        $cafes = $this->em->getRepository(Cafe::class)->findBy([], ['createdAt' => 'DESC']);

        return $this->json([
            'features' => array_map(static fn (Feature $f) => ['key' => $f->value, 'label' => $f->label(), 'description' => $f->description()], Feature::cases()),
            'cafes' => array_map(fn (Cafe $c) => $this->cafe($c, $owners, $accounts), $cafes),
        ]);
    }

    /** { features: {key: bool} } : ouvre ou ferme des fonctionnalités d'un établissement. */
    #[Route('/cafes/{id}', requirements: ['id' => '\d+'], methods: ['PATCH'])]
    public function update(int $id, Request $request): JsonResponse
    {
        $cafe = $this->em->find(Cafe::class, $id) ?? throw new NotFoundHttpException();
        $features = Payload::fromRequest($request)->map('features');
        foreach ($features as $key => $open) {
            $feature = Feature::tryFrom((string) $key) ?? throw new BusinessRuleException([sprintf('Fonctionnalité inconnue : %s.', $key)]);
            if (!\is_bool($open)) {
                throw new BusinessRuleException(['Indiquez true ou false pour chaque fonctionnalité.']);
            }
            $cafe->setFeature($feature, $open);
        }
        $this->em->flush();

        return $this->json(['features' => $cafe->getFeatures()]);
    }

    private function cafe(Cafe $c, array $owners, array $accounts): array
    {
        return [
            'id' => $c->getId(),
            'name' => $c->getName(),
            'businessType' => $c->getBusinessType()->value,
            'businessTypeLabel' => $c->getBusinessType()->label(),
            'owner' => $owners[$c->getId()] ?? null,
            'accounts' => $accounts[$c->getId()] ?? 0,
            'createdAt' => $c->getCreatedAt()->format('Y-m-d'),
            'features' => $c->getFeatures(),
        ];
    }
}
