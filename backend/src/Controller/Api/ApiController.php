<?php

namespace App\Controller\Api;

use App\Api\Presenter;
use App\Entity\Cafe;
use App\Entity\User;
use Doctrine\ORM\EntityManagerInterface;
use Symfony\Bundle\FrameworkBundle\Controller\AbstractController;
use Symfony\Component\HttpKernel\Exception\NotFoundHttpException;

/**
 * Base des contrôleurs de l'API du gérant.
 *
 * Isolation entre cafés : toute entité chargée par identifiant passe par own(),
 * qui renvoie 404 si elle appartient à un autre café.
 */
abstract class ApiController extends AbstractController
{
    public function __construct(
        protected readonly EntityManagerInterface $em,
        protected readonly Presenter $presenter,
    ) {
    }

    protected function cafe(): Cafe
    {
        $user = $this->getUser();
        if (!$user instanceof User || null === $user->getCafe()) {
            throw $this->createAccessDeniedException();
        }

        return $user->getCafe();
    }

    /**
     * @template T of object
     *
     * @param class-string<T> $class
     *
     * @return T
     */
    protected function own(string $class, int|string|null $id): object
    {
        $entity = null === $id ? null : $this->em->getRepository($class)->findOneBy(['id' => (int) $id, 'cafe' => $this->cafe()]);
        if (null === $entity) {
            throw new NotFoundHttpException();
        }

        return $entity;
    }
}
