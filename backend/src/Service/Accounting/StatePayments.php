<?php

namespace App\Service\Accounting;

use App\Entity\Cafe;
use App\Entity\Expense;
use App\Entity\ExpenseCategory;
use App\Enum\PaymentMethod;
use App\Exception\BusinessRuleException;
use Doctrine\ORM\EntityManagerInterface;

/**
 * Paiements à l'État (« J'ai payé ») : ils soldent la dette envers l'État dans les comptes (CNSS 453, impôts
 * retenus 432, TFP et FOPROLOS 436, TVA 43661) au lieu d'être comptés une seconde fois en charge.
 * Ils restent visibles dans les sorties d'argent (catégorie réservée, hors charges d'exploitation).
 */
final class StatePayments
{
    /** type => [clé réservée, nom de la catégorie, compte] */
    public const KINDS = [
        'cnss' => ['state_cnss', 'Paiement à la CNSS', '453'],
        'withholding' => ['state_withholding', 'Paiement des impôts retenus (IRPP, CSS)', '432'],
        'tfp' => ['state_tfp', 'Paiement TFP et FOPROLOS', '436'],
        'vat' => ['state_vat', 'Paiement de la TVA', '43661'],
        'tcl' => ['state_tcl', 'Paiement de la TCL', '437'],
        'advance_tax' => ['state_advance_tax', 'Acompte provisionnel', '434'],
    ];

    public function __construct(private readonly EntityManagerInterface $em)
    {
    }

    public static function isStateCategory(ExpenseCategory $category): bool
    {
        return str_starts_with((string) $category->getSystemKey(), 'state_');
    }

    public function record(Cafe $cafe, string $kind, int $amount, \DateTimeImmutable $paidOn, PaymentMethod $method, ?string $period): Expense
    {
        if (!isset(self::KINDS[$kind])) {
            throw new BusinessRuleException(['Paiement attendu : CNSS, impôts retenus, TFP et FOPROLOS, TVA, TCL ou acompte provisionnel.']);
        }
        if ($amount <= 0) {
            throw new BusinessRuleException(['Le montant doit être positif.']);
        }
        if ($paidOn > new \DateTimeImmutable('today')) {
            throw new BusinessRuleException(['La date du paiement ne peut pas être dans le futur.']);
        }
        [$key, $name, $account] = self::KINDS[$kind];
        $category = $this->em->getRepository(ExpenseCategory::class)->findOneBy(['cafe' => $cafe, 'systemKey' => $key]);
        if (null === $category) {
            $category = (new ExpenseCategory($cafe, $name, $account, false))->setSystemKey($key);
            $this->em->persist($category);
        }
        $label = $name.(null !== $period && '' !== trim($period) ? ' – '.mb_substr(trim($period), 0, 40) : '');
        $expense = new Expense($category, $label, $paidOn, $amount);
        $expense->markPaid($paidOn, $method);
        $this->em->persist($expense);
        $this->em->flush();

        return $expense;
    }
}
