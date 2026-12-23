<?php

namespace App\Controller\Api;

use App\Api\Payload;
use App\Entity\Employee;
use App\Entity\User;
use App\Enum\AccountRole;
use App\Exception\BusinessRuleException;
use App\Repository\UserRepository;
use App\Service\Mail\Mails;
use Symfony\Component\HttpFoundation\JsonResponse;
use Symfony\Component\HttpFoundation\Request;
use Symfony\Component\PasswordHasher\Hasher\UserPasswordHasherInterface;
use Symfony\Component\RateLimiter\RateLimiterFactory;
use Symfony\Component\Routing\Attribute\Route;

/**
 * Comptes de l'établissement, gérés par le propriétaire.
 * Le gérant voit la liste et peut activer ou désactiver les comptes des employés, rien d'autre.
 *
 * Le propriétaire reçoit un mot de passe provisoire, affiché une seule fois. Il peut l'envoyer par e-mail
 * (invitation : nom du café, liens de l'appli, identifiant et mot de passe) ou le transmettre lui-même
 * (SMS, WhatsApp). La personne le change à sa première connexion.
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
    public function create(Request $request, UserRepository $users, UserPasswordHasherInterface $hasher, Mails $mails, RateLimiterFactory $teamInvitationLimiter): JsonResponse
    {
        $this->denyAccessUnlessGranted('ROLE_OWNER');
        $this->limitInvitations($teamInvitationLimiter);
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

        return $this->json(['account' => $this->account($user), 'temporaryPassword' => $password]
            + $this->invitation($user, $password, $request, $mails, false !== $in->bool('invite', false)), 201);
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

    /**
     * Renvoyer l'invitation : nouveau mot de passe provisoire, envoyé par e-mail à la personne
     * (et rendu ici pour le partager autrement si l'e-mail ne part pas).
     */
    #[Route('/{id}/invite', methods: ['POST'], requirements: ['id' => '\d+'])]
    public function invite(int $id, Request $request, UserPasswordHasherInterface $hasher, Mails $mails, RateLimiterFactory $teamInvitationLimiter): JsonResponse
    {
        $this->denyAccessUnlessGranted('ROLE_OWNER');
        $this->limitInvitations($teamInvitationLimiter);
        $user = $this->own(User::class, $id);
        if ($user === $this->getUser() || AccountRole::Owner === $user->getRole()) {
            throw new BusinessRuleException(['On n\'invite que les comptes de l\'équipe (gérant, employés).']);
        }
        if (!$user->isActive()) {
            throw new BusinessRuleException(['Ce compte est désactivé : réactivez-le avant d\'envoyer l\'invitation.']);
        }
        $password = self::temporaryPassword();
        $user->setPassword($hasher->hashPassword($user, $password))->setMustChangePassword(true);
        $this->revokeTokens($user);
        $this->em->flush();

        return $this->json(['account' => $this->account($user), 'temporaryPassword' => $password] + $this->invitation($user, $password, $request, $mails, true));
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
        // Téléphone perdu : le mot de passe provisoire remet aussi la double authentification à zéro
        $user->disableTwoFactor();
        $this->revokeTokens($user);
        $this->em->flush();

        return $this->json(['account' => $this->account($user), 'temporaryPassword' => $password]);
    }

    /**
     * Message d'invitation (le même par e-mail et à partager), envoyé par e-mail si demandé.
     *
     * @return array{invitation: string, invitationSubject: string, emailSent: bool, emailConfigured: bool}
     */
    private function invitation(User $user, string $password, Request $request, Mails $mails, bool $send): array
    {
        $cafe = $this->cafe()->getName();
        $host = $request->getSchemeAndHttpHost();
        if (str_starts_with($host, 'http://') && !preg_match('#^http://(localhost|127\.|\[::1\])#', $host)) {
            $host = 'https://'.substr($host, 7);
        }
        $owner = $this->getUser() instanceof User ? $this->getUser()->getDisplayName() : 'Le propriétaire';
        $subject = sprintf('%s : votre accès à Mhasbi', $cafe);
        $text = implode("\n", [
            sprintf('Bonjour %s,', $user->getName() ?: ''),
            '',
            sprintf('%s vous a ouvert un compte Mhasbi pour %s (%s).', $owner, $cafe, mb_strtolower((string) $user->getRole()?->label())),
            '',
            'Ouvrir l\'appli : '.$host.'/app/?email='.rawurlencode($user->getEmail()),
            'Sur le téléphone : ouvrez ce lien, puis « Ajouter à l\'écran d\'accueil » pour l\'avoir comme une appli.',
            '',
            'Identifiant : '.$user->getEmail(),
            'Mot de passe provisoire : '.$password,
            '',
            'À la première connexion, vous choisirez votre propre mot de passe.',
            'Ne partagez pas ce message.',
        ]);

        return [
            'invitation' => $text,
            'invitationSubject' => $subject,
            'emailSent' => $send && $mails->send($user->getEmail(), $subject, $text),
            'emailConfigured' => $mails->configured(),
        ];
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
    public static function temporaryPassword(): string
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

    /** Comptes d'équipe créés ou invités par café et par jour : freine l'envoi d'e-mails « Mhasbi » en masse. */
    private function limitInvitations(RateLimiterFactory $limiter): void
    {
        if (!$limiter->create('cafe-'.$this->cafe()->getId())->consume()->isAccepted()) {
            throw new BusinessRuleException(['Trop de comptes créés ou invités aujourd\'hui : réessayez demain.']);
        }
    }
}
