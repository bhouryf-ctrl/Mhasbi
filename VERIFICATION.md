# Vérification avant le service « Contrôle anti-fuite »

Contrôle fait le 20 décembre 2026, en local et sur https://mhasbi-pjkj.onrender.com/app/.

| # | Point | Résultat | Détail |
|---|-------|----------|--------|
| 1 | `DESIGN_AUDIT.md` existe, tout coché | **Non terminé** | Le fichier existe : 18 éléments sont cochés, 73 restent à faire (le socle, le menu, l'accueil et les formules sont faits ; la plupart des autres écrans restent sur l'ancien style, avec seulement les nouvelles couleurs, polices et icônes appliquées par le thème). |
| 2 | Plus de valeurs codées en dur | **Non terminé** | Il reste 51 couleurs écrites en dur (dont 22 couleurs de catégories dans `article_image.dart`), 36 `Colors.white` et environ 150 tailles de police écrites à la main, répartis dans une vingtaine d'écrans. Ils sont remplacés écran par écran pendant la refonte. |
| 3 | Mode sombre, arabe, 360 / 768 / 1280 px | **Partiel** | Accueil, menu et formules vérifiés à 360 et 1280 px. Le mode sombre est prêt mais reste masqué, car les écrans pas encore refaits ont des couleurs en dur illisibles en sombre. Les traductions arabes des nouveaux textes sont mises de côté, à la demande du propriétaire. |
| 4 | Moments signature | **Partiel** | Faits : accueil selon l'heure, grille bento, cartes d'analyse, palette Ctrl/⌘+K. À faire : documents en ticket, rituel de fin de journée, jauges de stock, saisie rapide au clavier, voix mise en scène. |
| 5 | Plus de motif zellige dans l'interface | **OK** | Motif retiré du menu, de l'en-tête de l'accueil et des états vides ; absent de la connexion et des pages web (carte QR). Le composant est gardé pour les documents à partager. |
| 6 | Fond du menu | **OK** | `#17223F` → `#1B2848`, lueur safran à 7 %, filet blanc 6 % à droite. |
| 7 | Libellés, espacement, élément actif | **OK** | « Commandes fournisseurs », libellés sur 2 lignes au besoin, 24 px avant chaque groupe, actif = blanc 8 % + barre safran. |
| 8 | Formules | **OK** | 29 / 59 / 89 DT, 290 / 590 / 890 DT à l'année, « 2 mois offerts », cartes avec les seuls ajouts, comparatif collant. Configuration unique : la table `plan` en base, lue par la page et par le contrôle d'accès (`Cafe::hasFeature`). |
| 9 | Version en ligne | **Partiel** | Déploiement `67aa1be` en ligne à 23 h 52, serveur démarré sans erreur, page de connexion chargée sans erreur de console. Connexion non testée en ligne : le mot de passe du café de démo y est différent et ne doit pas être lu dans les réglages Render. L'API de connexion répond bien (refus normal d'un mauvais mot de passe). |

## Décision

Les points 1 à 4 représentent la majeure partie de la refonte, écran par écran. Ce travail continue après le service anti-fuite, qui est la mission prioritaire. Le nouveau service est construit directement avec les nouveaux composants : tokens, cartes KPI, pilules de statut, états vides et squelettes.

# Service « Contrôle anti-fuite »

## Le calcul

Pour chaque produit, entre deux comptages (passation de fin de service ou inventaire) :

- **consommation attendue** = ventes × composition des articles (les sorties de stock que la caisse enregistre déjà) ;
- **consommation réelle** = stock compté au début + livraisons − stock compté à la fin ;
- **pertes déclarées** (casse, périmé) : montrées à part et retirées de l'écart ;
- **écart non expliqué** = réelle − attendue − pertes, en quantité, en % de l'attendu et en dinars (coût des lots consommés, sinon coût moyen).

Statut selon la tolérance du produit (5 % par défaut, réglable de 1 à 50 %) : **Normal** jusqu'à la tolérance, **À surveiller** jusqu'au double, **Fuite probable** au-delà.
Côté argent, les manques de caisse comptée (espèces attendues − comptées) s'additionnent en « Argent non expliqué » ; un surplus n'efface pas une fuite.

**Données incomplètes**, avec la raison exacte, au lieu d'un chiffre faux : pas de comptage au début de la période, article vendu sans composition, produit vendu mais jamais compté.
Ventes sans service connu (caisse unique du jour, commandes à table) : l'analyse passe à la journée entière pour ce produit et ce jour, pour ne pas inventer d'écart au service du matin.

## Données réutilisées et ajoutées

Réutilisé sans changement : mouvements de stock (ventes déjà converties par les compositions, livraisons, pertes, ajustements de passation et d'inventaire), clôtures de caisse et comptage des espèces, planning (équipe présente), formules.

Ajouté (migration `Version20261224090000`, sans perte de données et réversible avec `doctrine:migrations:migrate prev`) :

- table `stock_count` : chaque comptage tel quel (compté et attendu), même quand il n'y a pas d'écart ; enregistrée par la passation et l'inventaire ;
- colonne `product.leak_tolerance` (5 par défaut) ;
- fonctions `leak_control` (formules Pro et Premium) et `leak_team` (Premium) ajoutées aux formules.

Adresses : `GET /api/leaks`, `GET /api/leaks/products/{id}`, `PUT /api/leaks/products/{id}/tolerance`, `GET /api/leaks/service`, `GET /api/leaks/team` (Premium). Ajouts : ligne « Fuite estimée du jour » dans `/api/summary` (et son texte à partager) et `/api/day`, alertes `leaks` dans `/api/alerts` (Premium, à partir de 1 DT), statut anti-fuite de chaque produit dans la réponse de la passation.

## Tests

- 11 tests du calcul (`tests/Unit/LeakCalculatorTest.php`) : expresso et café en grains, chicha et charbon, unités différentes (kg, cl, l), unité inconnue refusée, période sans comptage, article sans composition, perte déclarée, livraison au milieu du service, écart connu seulement par l'ajustement, ventes du jour sans service, seuils.
- 2 tests de bout en bout (`tests/Functional/LeakTest.php`) : facture, passation du matin, caisse du soir avec 1 DT manquant, passation du soir ; page, détail produit, ticket, tolérance, vue équipe, résumé du jour ; formule Essentiel verrouillée, Pro sans la vue équipe ni les alertes.
- Ensemble du serveur : 133 tests, tous réussis. Application : 26 tests, tous réussis, analyse sans remarque.
