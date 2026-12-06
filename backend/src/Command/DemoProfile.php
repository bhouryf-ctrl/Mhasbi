<?php

namespace App\Command;

use App\Enum\BusinessType;

/**
 * Données de démonstration selon l'activité : prix de vente, seuils de stock, fournisseurs,
 * factures, tickets de caisse de deux semaines, facture en attente, pertes et équipe.
 * Les produits et articles eux-mêmes viennent du catalogue de départ (StarterCatalog).
 */
final class DemoProfile
{
    /** @return array<string, mixed> */
    public static function for(BusinessType $type): array
    {
        return BusinessType::Restaurant === $type ? self::restaurant() : self::cafe();
    }

    /** @return array<string, mixed> */
    private static function cafe(): array
    {
        return [
            // Volume des ventes et des achats (un café de quartier avec une équipe de quatre)
            'volume' => 1.6,
            // Pas de couverts au café : le ticket moyen n'y a pas de sens
            'ticket' => null,
            'prices' => ['Expresso' => 1_500, 'Noisette' => 1_800, 'Cappuccino' => 3_500, 'Café latte' => 4_000, 'Chocolat chaud' => 4_000, 'Thé' => 1_200, 'Sirop' => 1_000, 'Canette de soda' => 2_500],
            'thresholds' => ['Café en grain' => 1_500, 'Lait' => 6_000, 'Chocolat en poudre' => 500, 'Sachet de thé' => 30, 'Sirop' => 4_000, 'Canette de soda' => 120],
            'descriptions' => ['Expresso' => 'Pur arabica, torréfié à Tunis'],
            'suppliers' => [
                'roaster' => ['Torréfaction du Sud', '1234567/A/M/000'],
                'dairy' => ['Laiterie Centrale', null],
                'drinks' => ['Boissons & Co', null],
            ],
            // Fournisseur payé en espèces (les autres par virement)
            'cashSupplier' => 'Laiterie Centrale',
            // [fournisseur, numéro, jour (depuis le début), lignes [désignation, quantité, prix unitaire, produit, unités de base par unité facturée]]
            'invoices' => [
                ['roaster', 'TS-2611', 0, [['Café grain Lavazza 1 kg', 6, 32_000, 'Café en grain', 1000], ['Chocolat poudre 1 kg', 2, 18_000, 'Chocolat en poudre', 1000]]],
                ['dairy', 'LC-0412', 0, [['Lait demi-écrémé 1 L', 24, 1_450, 'Lait', 1000]]],
                ['drinks', 'BC-889', 0, [['Sirop fraise 70 cl', 3, 8_400, 'Sirop', 700], ['Canette soda 33 cl x24', 3, 19_200, 'Canette de soda', 24], ['Thé vert boîte 100 sachets', 1, 9_500, 'Sachet de thé', 100]]],
                ['dairy', 'LC-0419', 3, [['Lait demi-écrémé 1 L', 24, 1_500, 'Lait', 1000]]],
                ['roaster', 'TS-2615', 4, [['Café grain Lavazza 1 kg', 4, 32_500, 'Café en grain', 1000]]],
                ['roaster', 'TS-2617', 8, [['Café grain Lavazza 1 kg', 6, 33_000, 'Café en grain', 1000]]],
                ['dairy', 'LC-0426', 9, [['Lait demi-écrémé 1 L', 24, 1_500, 'Lait', 1000]]],
                ['drinks', 'BC-902', 9, [['Canette soda 33 cl x24', 2, 19_200, 'Canette de soda', 24], ['Thé vert boîte 100 sachets', 1, 9_500, 'Sachet de thé', 100]]],
            ],
            // Libellé du ticket => [article, quantité vendue selon le jour]
            'sales' => [
                'EXPRESSO' => ['Expresso', static fn (int $d) => 38 + 3 * $d % 11],
                'NOISETTE' => ['Noisette', static fn (int $d) => 12 + $d % 4],
                'CAPPUCCINO' => ['Cappuccino', static fn (int $d) => 9 + $d % 3],
                'CAFE LATTE' => ['Café latte', static fn (int $d) => 4 + $d % 2],
                'CHOCOLAT' => ['Chocolat chaud', static fn (int $d) => 3 + $d % 3],
                'THE' => ['Thé', static fn (int $d) => 6 + $d % 4],
                'SIROP' => ['Sirop', static fn (int $d) => 5 + $d % 3],
                'SODA 33CL' => ['Canette de soda', static fn (int $d) => 6 + $d % 5],
            ],
            // Facture lue du jour, à vérifier : [fournisseur, numéro, photo, lignes [désignation, quantité, prix, total, confiance], totaux HT, TVA, timbre, TTC]
            'pending' => ['roaster', 'TS-2618', 'facture-TS-2618.jpg', [
                ['Café grain Lavazza 1 kg', 3, 33_000, 99_000, []],
                ['Gobelets carton 25 cl x50', 2, 6_500, 12_000, ['total' => 0.55]],
            ], [111_000, 21_090, 1_000, 133_090]],
            'losses' => [
                ['Lait', 2_000, 'yesterday', 'Bouteilles renversées'],
                ['Canette de soda', 2, 'yesterday', 'Canettes cabossées'],
                ['Lait', 1_000, 'today', 'Lait tourné'],
            ],
            'repair' => 'Joint machine à café',
            'roles' => ['Serveur', 'Caissière', 'Barman', 'Serveur'],
            // Planning type : jour (0 = lundi) => [personne (0 Sami, 1 Amira, 2 Youssef, 3 Karim), début, fin]
            'week' => [
                0 => [[0, 7, 15], [1, 8, 16], [2, 15, 23]],
                1 => [[0, 7, 15], [1, 8, 16], [2, 15, 23]],
                2 => [[3, 7, 15], [1, 8, 16], [2, 15, 23]],
                3 => [[0, 7, 15], [1, 8, 16], [3, 15, 23]],
                4 => [[0, 7, 15], [1, 8, 16], [2, 15, 23], [3, 18, 2]],
                5 => [[0, 8, 16], [2, 16, 1], [3, 18, 2]],
                6 => [[0, 8, 16], [1, 9, 15], [2, 16, 0]],
            ],
            'shiftNote' => [4, 3, 'Renfort match'],
            'overtimeNote' => 'Heures en plus (matchs)',
        ];
    }

    /** @return array<string, mixed> */
    private static function restaurant(): array
    {
        return [
            'volume' => 1.0,
            // Ticket moyen visé, pour en déduire le nombre de couverts
            'ticket' => 26_000,
            'prices' => ['Spaghetti bolognaise' => 14_000, 'Escalope de poulet' => 18_000, 'Salade tunisienne' => 6_000, 'Sandwich poulet' => 7_500, 'Eau minérale' => 1_500, 'Canette de soda' => 2_500],
            'thresholds' => ['Pâtes' => 3_000, 'Riz' => 10_000, 'Blanc de poulet' => 5_000, 'Viande hachée' => 2_000, 'Tomates' => 4_000, 'Huile d\'olive' => 1_000, 'Pain' => 40, 'Eau minérale 0,5 L' => 24, 'Canette de soda' => 24],
            'descriptions' => [
                'Spaghetti bolognaise' => 'Sauce maison, viande hachée de bœuf',
                'Escalope de poulet' => 'Servie avec riz et salade',
            ],
            'suppliers' => [
                'butcher' => ['Boucherie El Amen', '7654321/B/M/000'],
                'market' => ['Marché de gros Bir El Kassaa', null],
                'drinks' => ['Boissons & Co', null],
                'bakery' => ['Boulangerie du Coin', null],
            ],
            'cashSupplier' => 'Boulangerie du Coin',
            'invoices' => [
                ['butcher', 'BE-301', 0, [['Blanc de poulet (kg)', 25, 16_500, 'Blanc de poulet', 1000], ['Viande hachée de bœuf (kg)', 10, 28_000, 'Viande hachée', 1000]]],
                ['market', 'MG-1204', 0, [['Pâtes spaghetti 1 kg', 20, 2_400, 'Pâtes', 1000], ['Riz 1 kg', 15, 3_200, 'Riz', 1000], ['Tomates (kg)', 30, 1_800, 'Tomates', 1000], ['Huile d\'olive 1 L', 6, 14_000, 'Huile d\'olive', 1000]]],
                ['drinks', 'BC-889', 0, [['Eau minérale 0,5 L x12', 25, 4_200, 'Eau minérale 0,5 L', 12], ['Canette soda 33 cl x24', 9, 19_200, 'Canette de soda', 24]]],
                ['bakery', 'BD-77', 0, [['Pain (pièce)', 150, 200, 'Pain', 1]]],
                ['butcher', 'BE-309', 4, [['Blanc de poulet (kg)', 25, 16_500, 'Blanc de poulet', 1000], ['Viande hachée de bœuf (kg)', 10, 28_500, 'Viande hachée', 1000]]],
                ['market', 'MG-1215', 4, [['Pâtes spaghetti 1 kg', 20, 2_400, 'Pâtes', 1000], ['Tomates (kg)', 30, 1_900, 'Tomates', 1000]]],
                ['butcher', 'BE-318', 8, [['Blanc de poulet (kg)', 20, 17_000, 'Blanc de poulet', 1000], ['Viande hachée de bœuf (kg)', 8, 28_500, 'Viande hachée', 1000]]],
                ['market', 'MG-1226', 8, [['Tomates (kg)', 25, 1_900, 'Tomates', 1000], ['Riz 1 kg', 10, 3_200, 'Riz', 1000], ['Huile d\'olive 1 L', 4, 14_500, 'Huile d\'olive', 1000]]],
                ['bakery', 'BD-81', 7, [['Pain (pièce)', 150, 200, 'Pain', 1]]],
                ['drinks', 'BC-902', 9, [['Eau minérale 0,5 L x12', 10, 4_200, 'Eau minérale 0,5 L', 12], ['Canette soda 33 cl x24', 4, 19_200, 'Canette de soda', 24]]],
            ],
            'sales' => [
                'SPAGH BOLO' => ['Spaghetti bolognaise', static fn (int $d) => 14 + $d % 5],
                'ESCALOPE' => ['Escalope de poulet', static fn (int $d) => 11 + 2 * $d % 5],
                'SALADE TUN' => ['Salade tunisienne', static fn (int $d) => 9 + $d % 4],
                'SANDW POULET' => ['Sandwich poulet', static fn (int $d) => 16 + 3 * $d % 7],
                'EAU 0.5L' => ['Eau minérale', static fn (int $d) => 18 + $d % 6],
                'SODA 33CL' => ['Canette de soda', static fn (int $d) => 13 + $d % 5],
            ],
            // Sans photo : l'écran de vérification se remplit à la main ou depuis la photo prise par le testeur
            'pending' => ['market', 'MG-1240', null, [
                ['Tomates (kg)', 20, 1_900, 38_000, []],
                ['Pâtes spaghetti 1 kg', 10, 2_450, 24_500, ['total' => 0.55]],
            ], [62_500, 11_875, 1_000, 75_375]],
            'losses' => [
                ['Tomates', 2_000, 'yesterday', 'Tomates abîmées'],
                ['Pain', 6, 'yesterday', 'Pain rassis'],
                ['Blanc de poulet', 500, 'today', 'Date limite dépassée'],
            ],
            'repair' => 'Réparation de la friteuse',
            'roles' => ['Serveur', 'Caissière', 'Cuisinier', 'Serveur'],
            // Services du midi (11 h – 15 h) et du soir (18 h – 23 h) ; le cuisinier fait la coupure
            'week' => [
                0 => [[0, 11, 15], [1, 11, 19], [2, 10, 15], [2, 18, 23], [3, 18, 23]],
                1 => [[0, 11, 15], [1, 11, 19], [3, 18, 23]],
                2 => [[0, 11, 15], [1, 11, 19], [2, 10, 15], [2, 18, 23], [3, 18, 23]],
                3 => [[0, 11, 15], [1, 11, 19], [2, 10, 15], [2, 18, 23], [3, 18, 23]],
                4 => [[0, 11, 15], [0, 18, 23], [1, 11, 19], [2, 10, 15], [2, 18, 23], [3, 18, 23]],
                5 => [[0, 11, 15], [0, 18, 23], [2, 10, 15], [2, 18, 23], [3, 18, 23]],
                6 => [[1, 11, 19], [2, 10, 15], [3, 11, 15]],
            ],
            'shiftNote' => [4, 0, 'Renfort du vendredi soir'],
            'overtimeNote' => 'Heures en plus (services du soir)',
        ];
    }
}
