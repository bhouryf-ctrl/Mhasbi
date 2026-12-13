<?php

namespace App\Repository;

use App\Entity\User;
use Doctrine\Bundle\DoctrineBundle\Repository\ServiceEntityRepository;
use Doctrine\Persistence\ManagerRegistry;
use Symfony\Bridge\Doctrine\Security\User\UserLoaderInterface;

/**
 * @extends ServiceEntityRepository<User>
 */
class UserRepository extends ServiceEntityRepository implements UserLoaderInterface
{
    public function __construct(
        ManagerRegistry $registry,
        private readonly ?\Symfony\Component\PasswordHasher\Hasher\PasswordHasherFactoryInterface $hashers = null,
    ) {
        parent::__construct($registry, User::class);
    }

    /** Connexion : « Salah@… » ou « salah@… » désignent le même compte (les adresses sont enregistrées en minuscules). */
    public function loadUserByIdentifier(string $identifier): ?User
    {
        $user = $this->findOneBy(['email' => mb_strtolower(trim($identifier))]);
        // Adresse inconnue : même temps de calcul qu'un vrai mot de passe, pour qu'on ne puisse pas
        // deviner à la durée de la réponse quelles adresses ont un compte
        if (null === $user) {
            $this->hashers?->getPasswordHasher(User::class)->hash('mhasbi-compte-inconnu');
        }

        return $user;
    }
}
