<?php

namespace App\Service\Onboarding;

use App\Entity\Article;
use App\Entity\Cafe;
use App\Entity\ExpenseCategory;
use App\Entity\Product;
use App\Entity\User;
use App\Enum\BusinessType;
use Doctrine\ORM\EntityManagerInterface;
use Symfony\Component\PasswordHasher\Hasher\UserPasswordHasherInterface;

/**
 * Création d'un établissement (café, restaurant, commerce…) : le gérant, les catégories de charges,
 * puis le catalogue de départ de son activité, qu'il ajuste ensuite à ses produits et à ses prix.
 */
final class CafeOnboarding
{
    /**
     * Catégories de charges : nom => [compte proposé, charge d'exploitation].
     * Comptes du système comptable tunisien, à faire valider par le comptable du café.
     */
    private const EXPENSE_CATEGORIES = [
        'Électricité, eau, gaz' => ['6061', true],
        'Loyer' => ['6132', true],
        'Salaires' => ['640', true],
        'Charges sociales' => ['647', true],
        'Internet et téléphone' => ['626', true],
        'Entretien et réparations' => ['615', true],
        'Fournitures et emballages' => ['6068', true],
        'Frais bancaires' => ['627', true],
        'Honoraires (comptable, avocat)' => ['6226', true],
        'Impôts et taxes' => ['66', true],
        'Intérêts d\'emprunt' => ['651', true],
        'Remboursement de crédit (capital)' => ['16', false],
        'Autres charges' => ['658', true],
    ];

    public function __construct(
        private readonly EntityManagerInterface $em,
        private readonly UserPasswordHasherInterface $hasher,
        private readonly CafeDefaults $defaults,
        private readonly \App\Service\Billing\Subscriptions $subscriptions,
    ) {
    }

    public function create(string $cafeName, string $managerEmail, #[\SensitiveParameter] string $password, BusinessType $type = BusinessType::Cafe): User
    {
        $cafe = new Cafe($cafeName, $type);
        // Essai gratuit : toutes les fonctionnalités pendant 30 jours
        $this->subscriptions->startTrial($cafe);
        $this->em->persist($cafe);

        $manager = new User($managerEmail, $cafe);
        $manager->setPassword($this->hasher->hashPassword($manager, $password));
        $this->em->persist($manager);

        $this->em->persist((new ExpenseCategory($cafe, 'Achats de marchandises', '607'))->setSystemKey(ExpenseCategory::GOODS));
        foreach (self::EXPENSE_CATEGORIES as $name => [$account, $operating]) {
            $category = new ExpenseCategory($cafe, $name, $account, $operating);
            // Retenue à la source proposée (régime réel) : loyer 10 %, honoraires 10 % ; taux à faire valider par le comptable
            if (\in_array($name, ['Loyer', 'Honoraires (comptable, avocat)'], true)) {
                $category->setWithholdingRate(10.0);
            }
            $this->em->persist('Salaires' === $name ? $category->setSystemKey(ExpenseCategory::SALARIES) : $category);
        }

        $catalog = StarterCatalog::for($type);
        $products = [];
        foreach ($catalog['products'] as $name => [$unit, $containerSize]) {
            $products[$name] = (new Product($cafe, $name, $unit))->setContainerSize($containerSize);
            $this->em->persist($products[$name]);
        }

        $position = 0;
        foreach ($catalog['articles'] as $name => $spec) {
            [$category, $ingredients] = $spec;
            $article = (new Article($cafe, $name))->setCategory($category)->setPosition($position++);
            $article->setSoldByWeight($spec[2] ?? false);
            foreach ($ingredients as $product => $quantity) {
                $article->setIngredient($products[$product], $quantity);
            }
            $this->em->persist($article);
        }

        $this->em->flush();
        // Comptage des ventes, planning par poste, produits contrôlés à chaque service
        $this->defaults->apply($cafe, newCafe: true);
        $this->em->flush();

        return $manager;
    }
}
