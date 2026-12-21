<?php

namespace App\Service\Payroll;

use App\Entity\Cafe;
use App\Entity\StaffRequest;
use App\Entity\User;
use App\Enum\AccountRole;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Qui voit et qui répond aux demandes de l'équipe :
 * les serveurs et le gérant envoient des demandes et voient les leurs (le gérant voit aussi celles des employés) ;
 * seul le propriétaire les valide, et il peut revenir sur sa réponse.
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

    /** Seuls les serveurs et le gérant envoient des demandes. */
    public function canRequest(User $me): bool
    {
        return AccountRole::Owner !== $me->getRole();
    }

    /** Nombre de demandes qui attendent une réponse de ce compte. */
    public function toDecide(User $me, Cafe $cafe): int
    {
        if (AccountRole::Owner !== $me->getRole()) {
            return 0;
        }
        $pending = $this->em->getRepository(StaffRequest::class)->findBy(['cafe' => $cafe, 'status' => StaffRequest::PENDING]);

        return \count(array_filter($pending, fn (StaffRequest $r) => $this->canDecide($me, $r)));
    }

    /** La personne concernée est un employé (pas un gérant ni le propriétaire). */
    private function concernsEmployee(StaffRequest $r): bool
    {
        if (null !== $r->getEmployee()) {
            $account = $this->em->getRepository(User::class)->findOneBy(['employee' => $r->getEmployee()]);

            return null === $account || AccountRole::Employee === $account->getRole();
        }

        return AccountRole::Employee === $r->getAuthor()?->getRole();
    }
}
