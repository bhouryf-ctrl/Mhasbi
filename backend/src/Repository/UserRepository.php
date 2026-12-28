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
        // Compte d'un établissement ajouté : on y entre depuis le compte principal
        if (true === $user?->isLinked()) {
            $user = null;
        }
        // Adresse inconnue : même temps de calcul qu'un vrai mot de passe, pour qu'on ne puisse pas
        // deviner à la durée de la réponse quelles adresses ont un compte
        if (null === $user) {
            $this->hashers?->getPasswordHasher(User::class)->hash('mhasbi-compte-inconnu');
        }

        return $user;
    }

    /** Ferme les connexions d'une personne, dans tous ses établissements ; $exceptHash : l'appareil qui fait la demande. */
    public function closeSessions(User $user, string $exceptHash = ''): void
    {
        $this->getEntityManager()->createQuery('DELETE FROM App\Entity\ApiToken t WHERE t.tokenHash <> :except AND t.user IN (SELECT u.id FROM App\Entity\User u WHERE u = :main OR u.main = :main)')
            ->setParameters(['except' => $exceptHash, 'main' => $user->getMain()])->execute();
    }

    /** @return list<User> le propriétaire dans chacun de ses établissements, le principal d'abord */
    public function establishments(User $user): array
    {
        $main = $user->getMain();

        return [$main, ...$this->findBy(['main' => $main, 'active' => true], ['id' => 'ASC'])];
    }
}
