<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\Employee;
use App\Entity\User;
use App\Enum\AccountRole;
use App\Exception\BusinessRuleException;
use App\Repository\UserRepository;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\PasswordHasher\Hasher\UserPasswordHasherInterface;
use Symfony\Component\Routing\Attribute\Route;

/**
 * Comptes de l'établissement, gérés par le propriétaire.
 * Le gérant voit la liste et peut activer ou désactiver les comptes des employés, rien d'autre.
 *
 * Pas d'e-mail d'invitation : le propriétaire reçoit un mot de passe provisoire, affiché une seule fois,
 * qu'il transmet à la personne (de vive voix, SMS, WhatsApp). Elle le change à sa première connexion.
 */
#[Route('/api/accounts')]
final class AccountsController extends ApiController
{
    #[Route('', methods: ['GET'])]
    public function list(UserRepository $users): JsonResponse
    {
        $accounts = $users->findBy(['cafe' => $this->cafe()], ['id' => 'ASC']);
        // Comptes actifs d'abord, le propriétaire en tête, puis par nom
        $key = static fn (User $u) => [$u->isActive() ? 0 : 1, AccountRole::Owner === $u->getRole() ? 0 : 1, mb_strtolower($u->getDisplayName())];
        usort($accounts, static fn (User $a, User $b) => $key($a) <=> $key($b));

        return $this->json(array_map($this->account(...), $accounts));
    }

    /** { email, name, role: manager | employee, employeeId? } → { account, temporaryPassword } */
    #[Route('', methods: ['POST'])]
    public function create(Request $request, UserRepository $users, UserPasswordHasherInterface $hasher): JsonResponse
    {
        $this->denyAccessUnlessGranted('ROLE_OWNER');
        $in = Payload::fromRequest($request);
        $email = mb_strtolower(trim((string) $in->string('email', '', 180)));
        if (false === filter_var($email, \FILTER_VALIDATE_EMAIL)) {
            throw new BusinessRuleException(['Adresse e-mail invalide.']);
        }
        if (null !== $users->findOneBy(['email' => $email])) {
            throw new BusinessRuleException(['Cette adresse e-mail a déjà un compte Mhasbi.']);
        }

        $user = new User($email, $this->cafe(), $this->role($in));
        $this->apply($user, $in);
        $password = self::temporaryPassword();
        $user->setPassword($hasher->hashPassword($user, $password))->setMustChangePassword(true);
        $this->em->persist($user);
        $this->em->flush();
        // Comme au salon de thé : le gérant reçoit d'office le comptage des ventes (le propriétaire peut le retirer)
        $cafe = $this->cafe();
        if (AccountRole::Manager === $user->getRole() && $cafe->isSalesCountEnabled()) {
            $cafe->setSalesCount(true, [...$cafe->getSalesCountAccounts(), $user->getId()]);
            $this->em->flush();
        }

        return $this->json(['account' => $this->account($user), 'temporaryPassword' => $password], 201);
    }

    /** { name?, role?, employeeId?, active? } */
    #[Route('/{id}', methods: ['PUT'], requirements: ['id' => '\d+'])]
    public function update(int $id, Request $request): JsonResponse
    {
        $user = $this->own(User::class, $id);
        $in = Payload::fromRequest($request);
        if (!$this->isGranted('ROLE_OWNER')) {
            // Gérant : seulement activer ou désactiver un employé
            if (AccountRole::Employee !== $user->getRole()) {
                throw new BusinessRuleException(['Seul le propriétaire peut modifier ce compte.']);
            }
            if ([] !== array_diff(array_keys($request->toArray()), ['active'])) {
                throw new BusinessRuleException(['Le gérant peut seulement activer ou désactiver le compte d\'un employé.']);
            }
        }
        $self = $user === $this->getUser();
        if ($self && (($in->has('role') && AccountRole::Owner !== $this->role($in, allowOwner: true)) || false === $in->bool('active'))) {
            throw new BusinessRuleException(['Vous ne pouvez pas retirer vos propres droits de propriétaire.']);
        }
        if (!$self && AccountRole::Owner === $user->getRole()) {
            throw new BusinessRuleException(['Le compte d\'un autre propriétaire ne se modifie pas d\'ici.']);
        }
        if ($in->has('role')) {
            $user->setRole($this->role($in));
        }
        if ($in->has('active')) {
            $user->setActive((bool) $in->bool('active'));
            if (!$user->isActive()) {
                $this->revokeTokens($user);
            }
        }
        $this->apply($user, $in);
        $this->em->flush();

        return $this->json($this->account($user));
    }

    /** Nouveau mot de passe provisoire (oubli) ; les connexions en cours sont fermées. */
    #[Route('/{id}/reset-password', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function resetPassword(int $id, UserPasswordHasherInterface $hasher): JsonResponse
    {
        $this->denyAccessUnlessGranted('ROLE_OWNER');
        $user = $this->own(User::class, $id);
        if ($user === $this->getUser()) {
            throw new BusinessRuleException(['Changez votre propre mot de passe depuis « Mon compte ».']);
        }
        if (AccountRole::Owner === $user->getRole()) {
            throw new BusinessRuleException(['Le compte d\'un autre propriétaire ne se modifie pas d\'ici.']);
        }
        $password = self::temporaryPassword();
        $user->setPassword($hasher->hashPassword($user, $password))->setMustChangePassword(true);
        $this->revokeTokens($user);
        $this->em->flush();

        return $this->json(['account' => $this->account($user), 'temporaryPassword' => $password]);
    }

    private function apply(User $user, Payload $in): void
    {
        if ($in->has('name')) {
            $user->setName($in->string('name', null, 80));
        }
        if ($in->has('employeeId')) {
            $employeeId = $in->int('employeeId');
            $user->setEmployee(null === $employeeId ? null : $this->own(Employee::class, $employeeId));
        }
    }

    private function role(Payload $in, bool $allowOwner = false): AccountRole
    {
        $role = AccountRole::tryFrom((string) $in->string('role', 'employee'));
        if (null === $role || (AccountRole::Owner === $role && !$allowOwner)) {
            throw new BusinessRuleException(['Rôle attendu : gérant (manager) ou employé (employee).']);
        }

        return $role;
    }

    private function revokeTokens(User $user): void
    {
        $this->em->createQuery('DELETE FROM App\Entity\ApiToken t WHERE t.user = :user')->setParameter('user', $user)->execute();
    }

    /** 12 caractères faciles à dicter (sans 0/O, 1/l/I), en trois groupes : « k7mp-x3cv-qr9t ». */
    private static function temporaryPassword(): string
    {
        $alphabet = 'abcdefghjkmnpqrstuvwxyz23456789';
        $chars = '';
        for ($i = 0; $i < 12; ++$i) {
            $chars .= $alphabet[random_int(0, \strlen($alphabet) - 1)];
        }

        return implode('-', str_split($chars, 4));
    }

    /** @return array<string, mixed> */
    private function account(User $user): array
    {
        $role = $user->getRole();

        return [
            'id' => $user->getId(),
            'email' => $user->getEmail(),
            'name' => $user->getName(),
            'displayName' => $user->getDisplayName(),
            'role' => $role?->value,
            'roleLabel' => $role?->label(),
            'employeeId' => $user->getEmployee()?->getId(),
            'employee' => $user->getEmployee()?->getName(),
            'active' => $user->isActive(),
            'eveningSummary' => $user->wantsEveningSummary(),
            'me' => $user === $this->getUser(),
        ];
    }
}
