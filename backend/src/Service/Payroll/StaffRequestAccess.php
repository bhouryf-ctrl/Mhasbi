<?php

namespace App\Service\Payroll;

use App\Entity\Cafe;
use App\Entity\StaffRequest;
use App\Entity\User;
use App\Enum\AccountRole;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Qui voit et qui répond aux demandes de l'équipe :
 * les serveurs et le gérant envoient des demandes et voient les leurs (le gérant voit aussi celles des employés).
 * Parcours guidé : pour un employé, le gérant donne d'abord son avis (étape 1), puis le propriétaire décide (étape 2).
 * Seul le propriétaire valide, et il peut revenir sur sa réponse.
 */
final class StaffRequestAccess
{
    public function __construct(private readonly EntityManagerInterface $em)
    {
    }

    public function isMine(User $me, StaffRequest $r): bool
    {
        return $r->getAuthor() === $me || (null !== $me->getEmployee() && $r->getEmployee() === $me->getEmployee());
    }

    public function canSee(User $me, StaffRequest $r): bool
    {
        return $this->isMine($me, $r) || AccountRole::Owner === $me->getRole()
            || (AccountRole::Manager === $me->getRole() && $this->concernsEmployee($r));
    }

    /** Seul le propriétaire répond (jamais à une demande qui le concerne lui-même). */
    public function canDecide(User $me, StaffRequest $r): bool
    {
        return AccountRole::Owner === $me->getRole() && !$this->isMine($me, $r);
    }

    /** Le gérant donne son avis sur la demande d'un employé, tant qu'elle attend. */
    public function canReview(User $me, StaffRequest $r): bool
    {
        return AccountRole::Manager === $me->getRole() && StaffRequest::PENDING === $r->getStatus()
            && !$this->isMine($me, $r) && $this->concernsEmployee($r);
    }

    /** La demande attend encore l'avis d'un gérant (employé, et le café a un gérant actif). */
    public function awaitsReview(StaffRequest $r): bool
    {
        return StaffRequest::PENDING === $r->getStatus() && null === $r->getReview()
            && $this->concernsEmployee($r) && $this->hasManager($r->getCafe());
    }

    public function hasManager(Cafe $cafe): bool
    {
        foreach ($this->em->getRepository(User::class)->findBy(['cafe' => $cafe, 'active' => true]) as $user) {
            if (AccountRole::Manager === $user->getRole()) {
                return true;
            }
        }

        return false;
    }

    /** Seuls les serveurs et le gérant envoient des demandes. */
    public function canRequest(User $me): bool
    {
        return AccountRole::Owner !== $me->getRole();
    }

    /** Nombre de demandes qui attendent une réponse de ce compte. */
    public function toDecide(User $me, Cafe $cafe): int
    {
        if (AccountRole::Employee === $me->getRole()) {
            return 0;
        }
        $pending = $this->em->getRepository(StaffRequest::class)->findBy(['cafe' => $cafe, 'status' => StaffRequest::PENDING]);

        return \count(array_filter($pending, fn (StaffRequest $r) => $this->isNextStep($me, $r)));
    }

    /** C'est à ce compte d'agir maintenant : le gérant pour l'avis, le propriétaire une fois l'avis donné (ou sans gérant). */
    public function isNextStep(User $me, StaffRequest $r): bool
    {
        if (StaffRequest::PENDING !== $r->getStatus()) {
            return false;
        }
        if (AccountRole::Manager === $me->getRole()) {
            return $this->canReview($me, $r) && null === $r->getReview();
        }

        return $this->canDecide($me, $r) && !$this->awaitsReview($r);
    }

    /** La personne concernée est un employé (pas un gérant ni le propriétaire). */
    public function concernsEmployee(StaffRequest $r): bool
    {
        if (null !== $r->getEmployee()) {
            $account = $this->em->getRepository(User::class)->findOneBy(['employee' => $r->getEmployee()]);

            return null === $account || AccountRole::Employee === $account->getRole();
        }

        return AccountRole::Employee === $r->getAuthor()?->getRole();
    }
}
