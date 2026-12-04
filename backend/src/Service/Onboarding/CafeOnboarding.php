<?php

namespace App\Service\Onboarding;

use App\Entity\Article;
use App\Entity\Cafe;
use App\Entity\Product;
use App\Entity\User;
use App\Enum\Unit;
use Doctrine\ORM\EntityManagerInterface;
use Symfony\Component\PasswordHasher\Hasher\UserPasswordHasherInterface;

/**
 * Création d'un compte café : le gérant, puis les produits et recettes types
 * que chaque gérant ajuste ensuite à ses tasses et à ses dosages.
 */
final class CafeOnboarding
{
    /** Produits de base : nom => [unité, contenance du contenant]. */
    private const PRODUCTS = [
        'Café en grain' => [Unit::Gram, null],
        'Lait' => [Unit::Milliliter, null],
        'Chocolat en poudre' => [Unit::Gram, null],
        'Sachet de thé' => [Unit::Piece, null],
        'Sirop' => [Unit::Milliliter, 700],
        'Canette de soda' => [Unit::Piece, null],
    ];

    /** Recettes types : article => [catégorie, [produit => quantité par vente]]. */
    private const RECIPES = [
        'Expresso' => ['Boissons chaudes', ['Café en grain' => 14]],
        'Noisette' => ['Boissons chaudes', ['Café en grain' => 14, 'Lait' => 20]],
        'Cappuccino' => ['Boissons chaudes', ['Café en grain' => 14, 'Lait' => 120]],
        'Café latte' => ['Boissons chaudes', ['Café en grain' => 14, 'Lait' => 200]],
        'Chocolat chaud' => ['Boissons chaudes', ['Chocolat en poudre' => 25, 'Lait' => 200]],
        'Thé' => ['Boissons chaudes', ['Sachet de thé' => 1]],
        'Sirop' => ['Boissons fraîches', ['Sirop' => 20]],
        'Canette de soda' => ['Boissons fraîches', ['Canette de soda' => 1]],
    ];

    public function __construct(
        private readonly EntityManagerInterface $em,
        private readonly UserPasswordHasherInterface $hasher,
    ) {
    }

    public function create(string $cafeName, string $managerEmail, #[\SensitiveParameter] string $password): User
    {
        $cafe = new Cafe($cafeName);
        $this->em->persist($cafe);

        $manager = new User($managerEmail, $cafe);
        $manager->setPassword($this->hasher->hashPassword($manager, $password));
        $this->em->persist($manager);

        $products = [];
        foreach (self::PRODUCTS as $name => [$unit, $containerSize]) {
            $products[$name] = (new Product($cafe, $name, $unit))->setContainerSize($containerSize);
            $this->em->persist($products[$name]);
        }

        $position = 0;
        foreach (self::RECIPES as $name => [$category, $ingredients]) {
            $article = (new Article($cafe, $name))->setCategory($category)->setPosition($position++);
            foreach ($ingredients as $product => $quantity) {
                $article->setIngredient($products[$product], $quantity);
            }
            $this->em->persist($article);
        }

        $this->em->flush();

        return $manager;
    }
}
