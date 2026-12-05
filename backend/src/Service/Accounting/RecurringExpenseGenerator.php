<?php

namespace App\Service\Accounting;

use App\Entity\Cafe;
use App\Entity\Expense;
use App\Repository\ExpenseRepository;
use App\Repository\RecurringExpenseRepository;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Crée les charges des modèles récurrents (loyer, salaires…) pour chaque mois écoulé.
 * Idempotent : un mois déjà généré n'est jamais recréé, même si la charge a été modifiée.
 */
final class RecurringExpenseGenerator
{
    public function __construct(
        private readonly RecurringExpenseRepository $recurring,
        private readonly ExpenseRepository $expenses,
        private readonly EntityManagerInterface $em,
    ) {
    }

    /** @return int nombre de charges créées */
    public function generate(Cafe $cafe, \DateTimeImmutable $upTo): int
    {
        $created = 0;
        foreach ($this->recurring->findBy(['cafe' => $cafe, 'active' => true]) as $model) {
            $done = array_flip(array_column(
                $this->expenses->createQueryBuilder('e')->select('e.period')
                    ->where('e.recurring = :r')->setParameter('r', $model)
                    ->getQuery()->getScalarResult(),
                'period',
            ));
            $month = $model->getStartsOn()->modify('first day of this month');
            while ($month <= $upTo) {
                $date = $month->setDate((int) $month->format('Y'), (int) $month->format('m'), $model->getDayOfMonth());
                $period = $date->format('Y-m');
                if ($date >= $model->getStartsOn() && $date <= $upTo && !isset($done[$period])) {
                    $this->em->persist(Expense::fromRecurring($model, $date));
                    ++$created;
                }
                $month = $month->modify('first day of next month');
            }
        }
        if ($created > 0) {
            $this->em->flush();
        }

        return $created;
    }
}
