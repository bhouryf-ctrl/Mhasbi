# Audit design Mhasbi — « le carnet du gérant de café »

Inventaire de tous les éléments d'interface, avec une case par élément. Une case cochée veut dire que l'élément suit les nouveaux tokens et composants, et qu'il a été vérifié à 360 px et à 1280 px.

Les fichiers de l'application mobile sont dans `mobile/lib/`. Les pages web servies par le serveur sont dans `backend/templates/`.

## Bilan de la refonte des écrans internes (décembre 2026)

Les 17 écrans du quotidien ont été refaits un par un, et chacun a été mis en ligne à part. Les chiffres, les calculs et les appels au serveur n'ont pas changé : seules la structure et l'apparence ont changé. L'agent Pastrami a été ajouté pendant la refonte (voir `docs/PASTRAMI.md`).

Les écrans suivent tous le même modèle :

- **en-tête** `PageHeader` : titre, phrase d'explication, actions principales à droite ;
- **bande d'indicateurs** `KpiStrip` : 4 chiffres clés, souvent cliquables pour filtrer ;
- **deux colonnes** `TwoPane` : la liste ou le contenu principal à gauche, des cartes d'aide (`SideCard`, `InfoHint`) à droite. Sur téléphone, ces cartes passent sous le contenu ;
- **listes** : recherche, filtres en pastilles (`FilterPill`) et tri (`ListToolbar`), lignes avec une icône de couleur, des étiquettes d'état (`StatusPill`) et des montants alignés (`Amount`) ;
- **états vides illustrés** (`EmptyState`) ;
- **écrans en étapes** pour les saisies longues : fin de service en 3 étapes, fermer la caisse et recevoir une livraison en 4 étapes.

Chaque écran a été vérifié à 1280 px (ordinateur) et à 360 px (téléphone). Les images ci-dessous comparent l'ancienne version (commit `d5ba5d2`) à la nouvelle, avec les données de démonstration, à 1280 px.

| Écran | Ce qui change | Avant / après | Commit |
|---|---|---|---|
| Stock et pertes | Indicateurs, 4 tuiles d'action, jauges de niveau, filtres, « À commander » sur le côté | [image](docs/refonte/stock.jpg) | `3cd2dde` |
| Fin de service | Parcours en 3 étapes : service, comptage, vérification | [image](docs/refonte/fin-service.jpg) | `45dafdc` |
| Fermer la caisse | Parcours en 4 étapes : type, photos, infos, vérifier | [image](docs/refonte/fermer-caisse.jpg) | `77b9845` |
| Sorties d'argent | Indicateurs, actions en cartes, liste filtrable, anneau par catégorie | [image](docs/refonte/sorties.jpg) | `4d2f95d` |
| Commandes des tables | Indicateurs, colonnes « À valider » et « En préparation », plan de salle à côté | [image](docs/refonte/commandes-tables.jpg) | `0a00a5e`, `bd335f2` |
| Ma journée | En-tête, indicateurs, cartes d'action, produits vendus en vignettes | [image](docs/refonte/ma-journee.jpg) | `bd335f2` |
| Planning | Indicateurs de la semaine, tuiles (générer, recopier, règles), vue par personne ou par poste | [image](docs/refonte/planning.jpg) | `bd335f2` |
| Commandes fournisseurs | Indicateurs, cartes par fournisseur | [image](docs/refonte/commandes-fournisseurs.jpg) | `1b49ffb` |
| Fournisseurs | Indicateurs, liste filtrable, « À payer en premier » | [image](docs/refonte/fournisseurs.jpg) | `1b49ffb` |
| Contrôle anti-fuite | En-tête, filtres en pastilles, deux colonnes, jauge de fiabilité | [image](docs/refonte/anti-fuite.jpg) | `e00aa4d` |
| Articles et prix | Indicateurs, liste ou grille, catégories et tri, « À compléter » | [image](docs/refonte/articles.jpg) | `f679bca` |
| Tables et QR codes | Indicateurs cliquables, plan dans une carte, tables en grille, « Comment ça marche » | [image](docs/refonte/tables.jpg) | `34b2a36` |
| Bilan du mois | Indicateurs, « Des ventes au résultat » en barres, ingrédients par article, comparaison, TVA, achats par fournisseur | [image](docs/refonte/bilan-mois.jpg) | `7a8f2cf` |
| Banque et caisse | Indicateurs (filtrent les mouvements), à payer avec un bouton « Payer », répartition en anneau, contrôle de caisse | [image](docs/refonte/banque-caisse.jpg) | `7414f1d` |
| Factures et documents | Indicateurs, factures et clôtures en pastilles, recherche, filtres, tri, « À vérifier en premier » | [image](docs/refonte/factures.jpg) | `5563e8f` |
| Pointage | Sélecteur de jour, indicateurs, barre d'avancement, personnes par service, boutons Présent / En retard / Absent en couleur | [image](docs/refonte/pointage.jpg) | `dbf7737` |
| Réglages | Carte du café, groupes en cartes, préférences (langue, apparence), QR du menu sur le côté | [image](docs/refonte/reglages.jpg) | `d9a42aa` |

### Ce qui reste à faire

- Écrans pas encore refaits : connexion et inscription, accueil employé, compter les ventes, fiches détaillées (produit, facture, clôture, fournisseur), salaires, comptes et accès, back-office administrateur.
- Pages web des clients (menu public, commande à table, ticket, feuille de QR codes) : pas touchées.
- Arabe (RTL) : vérifié sur quelques écrans seulement ; les nouveaux textes de la refonte ne sont pas encore traduits.
- Mode sombre : il est proposé dans Réglages, mais tous les écrans n'ont pas été vérifiés en sombre.
- Sur téléphone, la boule de Pastrami cache parfois un montant en bas à droite d'une liste.

## 0. Socle (tokens, composants, structure)

- [x] Motif zellige retiré de l'interface ; gardé (4 % max) pour les documents générés à partager
- [x] Tokens couleurs clair / sombre, espacements, rayons, ombres chaudes, durées (`ui/tokens.dart`)
- [x] Polices : Bricolage Grotesque (titres, chiffres), IBM Plex Sans, IBM Plex Sans Arabic, chiffres tabulaires
- [x] Thème Material entièrement dérivé des tokens (`ui/widgets.dart` › `buildTheme`)
- [x] Un seul jeu d'icônes arrondi (Material Symbols Rounded), tailles 16 / 20 / 24
- [x] Boutons 44 px, effet d'appui 0,98, spinner intégré
- [x] Pilules de statut, pilule de variation, sparkline, carte KPI (`ui/kit.dart`)
- [x] Montant « display » avec un « DT » plus petit (`Amount`)
- [x] États vides illustrés (`EmptyState`), sans motif
- [x] Squelettes chauds (`Shimmer`, `PageSkeleton`) à la place des spinners du `Loader`
- [x] Erreur de chargement humaine + « Réessayer »
- [x] Toasts avec « Annuler » (`showDone(onUndo:)`), coche animée (`showSuccess`)
- [x] Transitions de page : fondu + glissement de 8 px, coupées si « réduire les animations »
- [x] Menu latéral ordinateur : fond bleu nuit dégradé + lueur safran (sans motif), élément actif blanc 8 % + barre safran, sous-menus animés, repliable (icônes seules), bloc profil, libellés jamais coupés
- [x] Barre du bas sur téléphone (Accueil, Ventes, Stock, Finances, Plus) + bouton central « + »
- [x] Recherche rapide Ctrl / ⌘ + K (pages et actions)
- [ ] Recherche rapide : articles, fournisseurs, employés, factures, actions récentes
- [x] Barre supérieure `PageHeader` (h1, sous-titre, actions, fil d'Ariane) sur chaque écran — écrans internes refaits, sans fil d'Ariane
- [ ] Champs : halo de focus primary-soft, validation en direct, clavier numérique pour les montants
- [x] Listes : en-têtes collants, survol surface-alt, filtres en pilules — filtres en pilules et survol faits, pas d'en-têtes collants
- [x] Mode sombre activé et proposé dans Réglages (le moteur est prêt, la bascule reste masquée)
- [ ] Bandeau hors ligne restylé
- [ ] Page 404 illustrée (web)

## 1. Accès et premier lancement

- [ ] Connexion (`login_screen.dart`) : deux panneaux sur ordinateur, carte sur téléphone
- [ ] Mot de passe oublié (fenêtre de `login_screen.dart`)
- [ ] Choix de la langue (menu de `login_screen.dart`, `LanguageSwitch`)
- [ ] Inscription / création d'établissement (`signup_screen.dart`, `_TypeCard`)
- [ ] Choisir son mot de passe (`choose_password_screen.dart`)
- [ ] Premier lancement en 4 étapes (établissement, carte, stock, équipe) — **n'existe pas aujourd'hui**
- [ ] Accueil employé (`employee_home.dart`) et « Mon planning » (`MyPlanningScreen`)
- [ ] Back-office administrateur (`admin_screen.dart` : cafés, demandes, formules, `_PlanDialog`)

## 2. Accueil et journée

- [x] Accueil : en-tête selon l'heure, grille bento, cartes KPI, courbe 7 jours, barres par article, cartes d'analyse (`dashboard_screen.dart`) — sans réorganisation par glisser-déposer
- [x] Ma journée : ruban de jours, carte héros « Solde », sélecteur de date (`day_screen.dart`)
- [ ] Fiche article vendu (`_ArticleSheet`)
- [ ] Résumé du jour en ticket + partage WhatsApp (`summary_screen.dart`)
- [ ] Carte « Résumé du jour » partageable en image
- [ ] Rituel de fin de journée (récapitulatif animé)

## 3. Ventes et commandes

- [x] Commandes des tables : liste, carte de commande, plan de salle (`orders_screen.dart`)
- [ ] Fenêtres : refus de commande, motif, ticket à imprimer (`orders_screen.dart`)
- [ ] Comptage des ventes : tuiles par catégorie, +1 / +5 / −1, total collant (`count_screen.dart`)
- [ ] Fenêtres du comptage : saisie d'une quantité, validation, remise à zéro, date
- [x] Passation / fin de service (`handover_screen.dart`, `_HandoverForm`, `_HandoverResult`)
- [ ] Clôture de caisse : vérification (`closure_screen.dart`, `_SaleLineEditor`)

## 4. Stock et achats

- [x] Stock : carte héros, 3 tuiles d'action, jauges de niveau (`stock_screen.dart`)
- [ ] Choix d'un produit (`_ProductPicker`)
- [ ] Fiche produit et historique (`ProductScreen`)
- [ ] Déclarer une perte (`_LossSheet`)
- [ ] Inventaire et résultat (`InventoryScreen`, `_ResultView`)
- [ ] Déclaration à la voix (`voice_screen.dart`)
- [x] Bon de commande + message fournisseur avec aperçu (`purchase_order_screen.dart`)
- [x] Fournisseurs, fiche fournisseur, fenêtre nouveau fournisseur (`suppliers_screen.dart`)

## 5. Carte et salle

- [x] Articles et prix en grille de cartes (`catalog_screen.dart`)
- [ ] Nouvel article / modifier (`ArticleEditor`, recette)
- [ ] Illustrations des articles (`article_image.dart`)
- [x] Tables et QR codes, fenêtres (nombre, nom, actions) (`tables_screen.dart`)

## 6. Documents

- [x] Documents : factures et clôtures, étapes « Envoyée → Lecture → À vérifier → Validée » (`documents_screen.dart`) — liste refaite, sans frise d'étapes
- [x] Scanner : zone de dépôt, vignettes, nombre de pages (`scan_screen.dart`)
- [ ] Vérification d'une facture en deux colonnes, champs incertains en safran (`invoice_screen.dart`)
- [ ] Fenêtres nouveau fournisseur / nouveau produit depuis une facture
- [ ] Facture et clôture en style « ticket » avec tampon
- [ ] Composants de document : pages, problèmes, paiement, supprimer, rouvrir (`document_widgets.dart`)

## 7. Finances

- [x] Bilan du mois : carte héros « Résultat », cascade (`management_screen.dart`) — indicateurs et barres « Des ventes au résultat »
- [ ] Export du mois (`month_export.dart`)
- [x] Trésorerie : carte héros « Disponible », barre Caisse / Banque, mouvements (`treasury_screen.dart`) — écran « Banque et caisse », répartition en anneau
- [x] Sorties d'argent : liste, formulaire, charges récurrentes (`expenses_screen.dart`)

## 8. Équipe

- [x] Planning : grille semaine, pilules par poste, avatars, mobile jour par jour (`planning_screen.dart`)
- [ ] Éditeur de créneau (`ShiftEditor`) et fiche employé (`_EmployeeEditor`, `TeamScreen`)
- [ ] Règles du planning, génération du mois (`planning_rules_screen.dart`)
- [x] Présence : boutons Présent / En retard / Absent (`attendance_screen.dart`)
- [ ] Salaires, paiement, historique (`payroll_screen.dart`)
- [ ] Comptes et accès, mot de passe temporaire, mon compte (`accounts_screen.dart`)

## 9. Réglages et formules

- [x] Réglages en cartes, apparence clair / sombre (`settings_screen.dart`, `_SalesCountSection`)
- [ ] Remise à zéro (`reset_section.dart`)
- [x] Agent Pastrami : boule, conversation, surbrillance des éléments, carte de la plateforme (`ui/pastrami.dart`, `docs/PASTRAMI.md`)
- [x] Formules : bannière d'essai, sélecteur, 3 cartes, comparatif collant, note de paiement (`subscription_screen.dart`)
- [ ] Formules : ton safran à 3 jours de la fin d'essai, Pro surélevée en bordure safran
- [ ] Demande d'abonnement (`_RequestSheet`), demande en attente, historique
- [ ] Fonction verrouillée : aperçu flouté + encart « Disponible dans la formule Pro »
- [ ] Fin d'essai : écran de choix sans bloquer la consultation

## 10. Côté client (pages web)

- [ ] Carte publique ouverte par le QR code (`templates/menu/show.html.twig`)
- [ ] Commande express à table : panier, n° de table, confirmation animée (`templates/orders/table_menu.html.twig`)
- [ ] Ticket de commande (`templates/orders/ticket.html.twig`)
- [ ] Feuille de QR codes à imprimer, chevalets (`templates/orders/qr_sheet.html.twig`)

## 11. Documents générés et partages

- [ ] Résumé du jour (texte WhatsApp et image)
- [ ] Planning partagé à l'équipe (texte, puis image)
- [ ] Message de bon de commande au fournisseur
- [ ] Exports Excel / comptables (`core/xlsx.dart`, `month_export.dart`)
- [ ] Pied « Généré avec Mhasbi » sur les documents

## 12. Vérifications transversales

- [ ] 360 / 768 / 1280 / 1440 px sans débordement
- [ ] Arabe (RTL) sur chaque écran
- [ ] Contraste AA en clair et en sombre, focus clavier visible
- [ ] Zones tactiles ≥ 44 px
