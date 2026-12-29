<?php

namespace App\Service\Trade;

use App\Enum\BusinessType;

/**
 * Le lexique des activités : le seul endroit où les mots changent selon le métier.
 *
 * L'application le reçoit (« words » dans /api/me et /api/business-types) et demande
 * « comment s'appelle la liste de vente ici ? », sans condition « si restaurant, si café » dans les écrans.
 * Des expressions entières, pour ne jamais écrire « de le café ». La traduction est dans mobile/lib/core/ar.dart.
 *
 * Ces mots sont seulement affichés : les valeurs utilisées par les calculs (« kitchen », « bar »,
 * familles « Cuisine » et « Boissons ») ne changent pas, ni les catégories et les articles déjà créés.
 */
final class Lexicon
{
    /**
     * @return array{
     *     place: string, ofPlace: string, yourPlace: string, exampleName: string,
     *     listTitle: string, listSub: string, onlineList: string, publicTitle: string, menuGroup: string,
     *     itemTitle: string, addItem: string, exampleItem: string, searchItem: string, categories: list<string>, courses: list<string>,
     *     kitchen: string, bar: string, stations: string, stationsSub: string, sendOrder: string, orderSent: string, toKitchen: string, toBar: string, toBoth: string,
     *     addIngredient: string, breakage: string, food: string, splitBy: string, costFrom: string,
     *     posts: list<string>, promises: list<string>, starter: string
     * }
     */
    public static function for(BusinessType $type): array
    {
        return match ($type) {
            BusinessType::Cafe => [
                'place' => 'le café', 'ofPlace' => 'du café', 'yourPlace' => 'votre café', 'exampleName' => 'Café des Amis',
                'exampleItem' => 'Expresso', 'searchItem' => 'Rechercher un article (expresso, thé…)',
                'categories' => ['Boissons chaudes', 'Boissons fraîches', 'Jus', 'Chicha', 'À grignoter'],
                'courses' => ['Boisson', 'À manger'],
                'kitchen' => 'Préparation', 'bar' => 'Comptoir', 'stations' => 'Comptoir et préparation',
                'toKitchen' => 'Passer en préparation', 'toBar' => 'Passer au comptoir', 'toBoth' => 'Passer au comptoir et en préparation',
                'stationsSub' => 'Les commandes à préparer, à laisser ouvert sur une tablette',
                'sendOrder' => 'Envoyer au comptoir', 'orderSent' => 'Commande envoyée au comptoir',
                'breakage' => 'Verres, chichas… à chaque fin de service', 'food' => 'À manger',
                'posts' => ['Serveur', 'Caissier', 'Comptoir', 'Chicha'],
                'promises' => [
                    'Votre carte avec vos prix, en ligne avec un QR code',
                    'Les commandes envoyées depuis la table, avec un QR code par table',
                    'Le comptage des ventes ou la caisse',
                    'Le stock de café, de lait et de charbon, avec la casse des verres et des chichas',
                    'Le planning et la paie de vos serveurs',
                ],
                'starter' => 'Au départ : des boissons courantes avec leurs recettes.',
            ] + self::menu(),
            BusinessType::TeaRoom => [
                'place' => 'le salon de thé', 'ofPlace' => 'du salon de thé', 'yourPlace' => 'votre salon de thé', 'exampleName' => 'Salon Jasmin',
                'exampleItem' => 'Thé aux pignons', 'searchItem' => 'Rechercher un article (thé, mille-feuille…)',
                'categories' => ['Thés', 'Boissons chaudes', 'Pâtisseries', 'Viennoiseries', 'Boissons fraîches'],
                'courses' => ['Boisson', 'Pâtisserie'],
                'kitchen' => 'Pâtisserie', 'bar' => 'Comptoir', 'stations' => 'Comptoir et pâtisserie',
                'toKitchen' => 'Passer à la pâtisserie', 'toBar' => 'Passer au comptoir', 'toBoth' => 'Passer au comptoir et à la pâtisserie',
                'stationsSub' => 'Les commandes à préparer, à laisser ouvert sur une tablette',
                'sendOrder' => 'Envoyer au comptoir', 'orderSent' => 'Commande envoyée au comptoir',
                'breakage' => 'Verres, vaisselle… à chaque fin de service', 'food' => 'À manger',
                'posts' => ['Serveur', 'Pâtissier', 'Vendeur'],
                'promises' => [
                    'Votre carte avec vos prix, en ligne avec un QR code',
                    'Les réservations de tables, en ligne ou au téléphone',
                    'Les commandes de gâteaux, avec acompte et date de retrait',
                    'La production du jour de la pâtisserie',
                    'Le planning et la paie de votre équipe',
                ],
                'starter' => 'Au départ : des thés, des cafés et des pâtisseries avec leurs recettes.',
            ] + self::menu(),
            BusinessType::Restaurant => [
                'place' => 'le restaurant', 'ofPlace' => 'du restaurant', 'yourPlace' => 'votre restaurant', 'exampleName' => 'Restaurant du Port',
                'exampleItem' => 'Loup grillé', 'searchItem' => 'Rechercher un article (loup, salade…)',
                'categories' => ['Entrées', 'Plats', 'Poissons', 'Viandes', 'Pâtes et pizzas', 'Desserts', 'Boissons'],
                'courses' => ['Entrée', 'Plat', 'Dessert'],
                'kitchen' => 'Cuisine', 'bar' => 'Bar', 'stations' => 'Cuisine et bar',
                'toKitchen' => 'Passer en cuisine', 'toBar' => 'Passer au bar', 'toBoth' => 'Passer au bar et en cuisine',
                'stationsSub' => 'Les plats à préparer, à laisser ouvert sur une tablette',
                'sendOrder' => 'Envoyer en cuisine', 'orderSent' => 'Commande envoyée en cuisine',
                'breakage' => 'Assiettes, verres… à chaque fin de service', 'food' => 'Cuisine',
                'posts' => ['Cuisinier', 'Serveur', 'Caissier'],
                'promises' => [
                    'Votre carte avec vos prix, en ligne avec un QR code',
                    'Les réservations de tables, en ligne ou au téléphone',
                    'Les commandes à table, envoyées en cuisine et au bar',
                    'L\'addition par table et la caisse',
                    'Le stock calculé avec les recettes de vos plats',
                    'Le planning et la paie de votre équipe',
                ],
                'starter' => 'Au départ : quelques plats types avec leurs ingrédients, à adapter.',
            ] + self::menu(),
            BusinessType::Bakery => [
                'place' => 'la boulangerie', 'ofPlace' => 'de la boulangerie', 'yourPlace' => 'votre boulangerie', 'exampleName' => 'Boulangerie El Baraka',
                'listSub' => 'Vos produits, au bon prix, avec leur recette',
                'exampleItem' => 'Baguette', 'searchItem' => 'Rechercher un produit (baguette, croissant…)',
                'categories' => ['Pains', 'Viennoiseries', 'Pâtisseries', 'Salés', 'Boissons'],
                'courses' => ['Salé', 'Dessert', 'Boisson'],
                'costFrom' => 'recipe', 'kitchen' => 'Fournil', 'stations' => 'Fournil', 'addIngredient' => 'Ajouter une matière première',
                'toKitchen' => 'Passer au fournil', 'toBar' => 'Passer au comptoir', 'toBoth' => 'Passer au comptoir et au fournil',
                'breakage' => 'Plateaux, invendus… à chaque fin de service',
                'posts' => ['Boulanger', 'Vendeur'],
                'promises' => [
                    'Vos produits et vos prix, en ligne avec un QR code',
                    'La production du jour et les invendus',
                    'Les commandes de gâteaux, avec acompte et date de retrait',
                    'Le stock de farine, de beurre et de sucre',
                    'Le planning et la paie de votre équipe',
                ],
                'starter' => 'Au départ : des pains, viennoiseries et pâtisseries avec leurs recettes.',
            ] + self::products(),
            BusinessType::Grocery => [
                'place' => 'l\'épicerie', 'ofPlace' => 'de l\'épicerie', 'yourPlace' => 'votre épicerie', 'exampleName' => 'Épicerie du Coin',
                'exampleItem' => 'Lait 1 L', 'searchItem' => 'Rechercher un produit (lait, sucre…)',
                'categories' => ['Boissons', 'Crèmerie', 'Épicerie', 'Hygiène', 'Entretien'],
                'posts' => ['Caissier', 'Vendeur'],
                'promises' => [
                    'Vos produits et vos prix, en ligne avec un QR code',
                    'Le stock de chaque produit et les produits à commander',
                    'Les factures de vos fournisseurs',
                    'Le comptage des ventes ou la caisse',
                    'Les crédits de vos clients',
                ],
                'starter' => 'Au départ : des produits courants vendus à l\'unité.',
            ] + self::products(),
            BusinessType::Shop => [
                'place' => 'la boutique', 'ofPlace' => 'de la boutique', 'yourPlace' => 'votre boutique', 'exampleName' => 'Boutique Lina',
                'posts' => ['Vendeur'],
                'promises' => [
                    'Vos articles et vos prix, en ligne avec un QR code',
                    'Le stock de chaque article et les articles à commander',
                    'Les factures de vos fournisseurs',
                    'Le comptage des ventes ou la caisse',
                    'Les crédits de vos clients',
                ],
            ] + self::neutral(),
            BusinessType::Other => [
                'promises' => [
                    'Vos articles et vos prix, en ligne avec un QR code',
                    'Le stock et les articles à commander',
                    'Les factures de vos fournisseurs',
                    'Le comptage des ventes ou la caisse',
                    'Le planning et la paie de votre équipe',
                ],
            ] + self::neutral(),
        };
    }

    /** Café, salon de thé, restaurant : une carte, une salle. */
    private static function menu(): array
    {
        return [
            'listTitle' => 'Carte et prix', 'listSub' => 'Votre carte, au bon prix, avec les recettes', 'onlineList' => 'Carte en ligne', 'publicTitle' => 'Carte',
            'menuGroup' => 'Carte et salle', 'splitBy' => 'family', 'costFrom' => 'recipe',
        ] + self::neutral();
    }

    /** Boulangerie, épicerie : on y vend des produits. */
    private static function products(): array
    {
        return [
            'listTitle' => 'Produits et prix', 'listSub' => 'Vos produits, au bon prix, avec leur stock', 'publicTitle' => 'Nos produits et nos prix',
            'menuGroup' => 'Produits et prix', 'itemTitle' => 'Produit', 'addItem' => 'Nouveau produit',
        ] + self::neutral();
    }

    /** Les mots qui conviennent à tout le monde. */
    private static function neutral(): array
    {
        return [
            'place' => 'l\'établissement', 'ofPlace' => 'de l\'établissement', 'yourPlace' => 'votre établissement', 'exampleName' => 'Mon établissement',
            'listTitle' => 'Articles et prix', 'listSub' => 'Vos articles, au bon prix, avec leur stock', 'onlineList' => 'Prix en ligne', 'publicTitle' => 'Nos articles et nos prix',
            'menuGroup' => 'Articles et prix', 'itemTitle' => 'Article', 'addItem' => 'Nouvel article', 'exampleItem' => '', 'searchItem' => 'Rechercher un article',
            'categories' => [],
            // Étapes d'un menu à prix fixe ; vide : l'activité n'en vend pas
            'courses' => [],
            'kitchen' => 'Préparation', 'bar' => 'Comptoir', 'stations' => 'Préparation', 'stationsSub' => 'Les commandes à préparer, à laisser ouvert sur une tablette',
            'sendOrder' => 'Envoyer la commande', 'orderSent' => 'Commande envoyée', 'addIngredient' => 'Ajouter un ingrédient',
            'toKitchen' => 'Passer en préparation', 'toBar' => 'Passer au comptoir', 'toBoth' => 'Passer au comptoir et en préparation',
            'breakage' => 'Articles abîmés… à chaque fin de service', 'food' => 'À manger', 'splitBy' => 'category', 'costFrom' => 'stock',
            'posts' => ['Vendeur', 'Caissier'], 'promises' => [], 'starter' => 'Au départ : une liste vide. Vous créez vos articles et vos catégories.',
        ];
    }
}
