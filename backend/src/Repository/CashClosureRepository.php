<?php

namespace App\Repository;

use App\Entity\Cafe;
use App\Entity\CashClosure;
use App\Enum\DocumentStatus;
use App\Service\Analytics\SalesHistoryImport;
use Doctrine\Bundle\DoctrineBundle\Repository\ServiceEntityRepository;
use Doctrine\Persistence\ManagerRegistry;

/**
 * @extends ServiceEntityRepository<CashClosure>
 */
class CashClosureRepository extends ServiceEntityRepository
{
    public function __construct(ManagerRegistry $registry)
    {
        parent::__construct($registry, CashClosure::class);
    }

    /** Une autre clôture validée pour la même caisse et le même jour. */
    /**
     * Bordereau de la même caisse, le même jour, dans l'un des statuts donnés (validé par défaut).
     *
     * @param list<DocumentStatus> $statuses
     */
    public function findDuplicate(CashClosure $closure, array $statuses = [DocumentStatus::Validated]): ?CashClosure
    {
        if (null === $closure->getBusinessDate()) {
            return null;
        }

        $qb = $this->createQueryBuilder('c')
            ->where('c.cafe = :cafe')
            // « Soir », « soir » et « SOIR » sont la même caisse
            ->andWhere('LOWER(TRIM(c.register)) = :register')
            ->andWhere('c.businessDate = :date')
            ->andWhere('c.status IN (:statuses)')
            // Un ticket qui vérifie le comptage n'est pas une vente
            ->andWhere('c.ticketCheck IS NULL')
            ->setParameter('cafe', $closure->getCafe())
            ->setParameter('register', mb_strtolower(trim((string) $closure->getRegister())))
            ->setParameter('date', $closure->getBusinessDate(), 'date_immutable')
            ->setParameter('statuses', $statuses)
            ->setMaxResults(1);
        if (null !== $closure->getId()) {
            $qb->andWhere('c.id <> :id')->setParameter('id', $closure->getId());
        }

        return $qb->getQuery()->getOneOrNullResult();
    }

    /**
     * Le même ticket déjà envoyé, même sous un autre service ou une autre date : même numéro sur la même caisse,
     * ou même total avec le même numéro (le même jour imprimé quand le numéro manque).
     */
    public function findSameTicket(CashClosure $closure): ?CashClosure
    {
        $total = $closure->getTotalCollected();
        $day = $closure->getTicketDate() ?? $closure->getBusinessDate();
        if (null === $day || (null === $closure->getTicketNumber() && null === $total)) {
            return null;
        }
        $qb = $this->createQueryBuilder('c')->where('c.cafe = :cafe')
            ->andWhere('c.businessDate BETWEEN :from AND :to')
            ->setParameter('cafe', $closure->getCafe())
            // Une caisse remise à zéro recommence ses numéros : on ne remonte pas plus loin
            ->setParameter('from', $day->modify('-60 days'), 'date_immutable')->setParameter('to', $day->modify('+60 days'), 'date_immutable')
            ->orderBy('c.id', 'ASC');
        if (null !== $closure->getId()) {
            $qb->andWhere('c.id <> :id')->setParameter('id', $closure->getId());
        }
        $register = mb_strtolower(trim($closure->getRegister()));
        foreach ($qb->getQuery()->getResult() as $other) {
            if (!$other->isTicket() && !$other->isCheck()) {
                continue;
            }
            $sameTotal = null !== $total && $total > 0 && $total === ($other->getTicketCheck()['total'] ?? $other->getTotalCollected());
            if (null !== $closure->getTicketNumber() && null !== $other->getTicketNumber()) {
                if ($closure->getTicketNumber() === $other->getTicketNumber() && ($sameTotal || $register === mb_strtolower(trim($other->getRegister())))) {
                    return $other;
                }
                continue;
            }
            // Sans numéro : même total et même date imprimés. Deux services au même total, sans date lue, restent possibles
            if ($sameTotal && null !== $closure->getTicketDate() && $closure->getTicketDate()->format('Y-m-d') === $other->getTicketDate()?->format('Y-m-d')) {
                return $other;
            }
        }

        return null;
    }

    /** Un autre ticket du même jour vérifie déjà le comptage : comparer un second ticket à toute la journée fausserait l'écart. */
    public function otherCheck(CashClosure $closure): ?CashClosure
    {
        if (!$closure->isCheck() || null === $closure->getBusinessDate()) {
            return null;
        }
        foreach ($this->findBy(['cafe' => $closure->getCafe(), 'businessDate' => $closure->getBusinessDate()], ['id' => 'ASC']) as $c) {
            if ($c->getId() !== $closure->getId() && $c->isCheck() && mb_strtolower(trim($c->getRegister())) === mb_strtolower(trim($closure->getRegister()))) {
                return $c;
            }
        }

        return null;
    }

    /**
     * Ventes du même jour saisies dans Mhasbi (caisse, tables, comptage d'un autre service) : un ticket de toute la journée
     * les compterait deux fois. Un ticket qui vérifie le comptage n'ajoute rien : il n'y en a pas.
     *
     * @return list<CashClosure>
     */
    public function otherSales(CashClosure $closure): array
    {
        if (null === $closure->getBusinessDate() || $closure->isCheck()) {
            return [];
        }

        return array_values(array_filter(
            $this->findBy(['cafe' => $closure->getCafe(), 'businessDate' => $closure->getBusinessDate()], ['id' => 'ASC']),
            static fn (CashClosure $c) => $c->getId() !== $closure->getId() && !$c->isCheck() && !$c->isTicket()
                && SalesHistoryImport::REGISTER !== $c->getRegister() && ($c->getTotalCollected() ?? 0) > 0,
        ));
    }

    /** @return list<CashClosure> */
    public function forCafe(Cafe $cafe, ?DocumentStatus $status = null, int $limit = 50, int $offset = 0): array
    {
        $criteria = ['cafe' => $cafe];
        if (null !== $status) {
            $criteria['status'] = $status;
        }

        return $this->findBy($criteria, ['createdAt' => 'DESC'], $limit, $offset);
    }
}
