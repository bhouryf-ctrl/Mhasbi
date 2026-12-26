<?php

namespace App\Service\Register;

use App\Entity\Cafe;
use App\Entity\Expense;
use App\Entity\ExpenseCategory;
use App\Enum\PaymentMethod;
use Doctrine\ORM\EntityManagerInterface;

/** Dépenses payées avec l'argent du tiroir. */
final class DrawerExpenses
{
    public function __construct(private readonly EntityManagerInterface $em)
    {
    }

    public function create(Cafe $cafe, string $label, \DateTimeImmutable $day, int $amount, string $origin, ?ExpenseCategory $category = null): Expense
    {
        $expense = (new Expense($category ?? $this->category($cafe), $label, $day, $amount))->markPaid($day, PaymentMethod::Cash)->setOrigin($origin);
        $this->em->persist($expense);

        return $expense;
    }

    /** Sans catégorie choisie : « Autres charges », sinon la première ordinaire */
    private function category(Cafe $cafe): ExpenseCategory
    {
        $all = $this->em->getRepository(ExpenseCategory::class)->findBy(['cafe' => $cafe, 'systemKey' => null], ['name' => 'ASC']);
        foreach ($all as $c) {
            if ('Autres charges' === $c->getName()) {
                return $c;
            }
        }
        if ([] === $all) {
            $c = new ExpenseCategory($cafe, 'Autres charges', '658');
            $this->em->persist($c);

            return $c;
        }

        return $all[0];
    }
}
