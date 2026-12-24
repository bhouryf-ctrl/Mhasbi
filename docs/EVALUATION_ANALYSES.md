# Vérification de la partie « Analyses » de Mhasbi

Décembre 2026. Vérification faite par un agent IA, analyste de données pour cafés et restaurants. Il a lu le code du serveur et de l'application, et lancé les tests existants. Il n'a modifié aucun fichier de code.

Ce rapport fait suite à `docs/EVALUATION_TABLEAUX_DE_BORD.md`. Celui-là demandait : « l'écran aide-t-il à décider ? ». Celui-ci demande : **« les chiffres sont-ils justes ? »**.

Quelques mots utilisés :
- **TTC** : prix payé par le client, TVA comprise. **HT** : sans la TVA.
- **Marge** : ce qui reste d'une vente après le coût des ingrédients.
- **Jour de vente** : jour où le café a vendu quelque chose (les jours fermés ne comptent pas).
- **Clôture** : l'enregistrement des ventes d'un service ou d'une journée (caisse Mhasbi, comptage, photo du ticket, import).

---

## 1. Avis global

**Avis : pas encore validable telle quelle. Elle le sera avec réserves une fois corrigés les 4 points critiques (partie 3.1).**

**Note : 6/10.**

En résumé :
- **Ce qui est solide.** La plupart des calculs sont justes et prudents. Les jours fermés sont bien écartés des moyennes. Les comparaisons d'un mois en cours se font sur le même nombre de jours. Les objectifs écartent les produits vendus moins d'un jour sur deux. Je n'ai trouvé **aucune division par zéro**. Le suivi pendant le service **ne compte pas deux fois** les ventes de caisse et de tables : chaque ticket et chaque commande est rattaché tout de suite à la vente du jour (`RegisterSales.php:143`, `ExpressOrders.php:165`). Le code d'en direct ne rajoute que les ventes sans clôture (`TeamGoalController.php:372-376`). Les tests passent : `AnalyticsTest` (6 tests), `AccountingTest` (19 tests, dont marges, classement de la carte, décisions et objectifs), `LeakTest` (3 tests).
- **Ce qui empêche de valider.**
  1. Le chiffre d'affaires est encore calculé de **3 façons différentes** selon l'écran.
  2. Les **ventes au poids** sont comptées en grammes dans 4 analyses : les salons de thé ont des chiffres faux.
  3. Un **café qui n'a encore saisi aucune recette** voit « marge 0 » et une grosse perte dans « Marges ».
  4. Des **plats tunisiens courants** (couscous, ojja, brik, lablabi…) ne sont rangés ni en « cuisine » ni en « boissons ». Les parts, les marges par famille et le classement de la carte sont donc faussés.
- Plusieurs points déjà signalés dans le premier rapport **ne sont pas encore corrigés** : la journée en cours comptée comme une journée entière, les objectifs différents de l'Accueil, les « 5 desserts × 30 jours ».

Les tests ne couvrent pas ces cas : vente au poids dans les analyses, café sans recette, serveur en coupure, Ramadan en cours, remises partenaires dans le classement de la carte.

---

## 2. Écran par écran : juste, faux ou à vérifier

| Écran / indicateur | Verdict | Explication |
|---|---|---|
| **Accueil** › ventes du jour, 7 jours, 30 jours | Juste, mais pas le même chiffre qu'ailleurs | Ventes **validées**, encaissées, **moins** les remises partenaires (`DashboardStats.php:24`, `:37`). Les Analyses comptent autrement (voir 3.1-A). |
| **Accueil** › évolution en % | À vérifier | Avec la caisse Mhasbi et un seul service au planning, la journée est jugée « complète » dès le premier ticket. Le % compare alors une journée à moitié faite à une journée entière (`DashboardStats.php:129-139`). |
| **Accueil** › objectif du jour | Juste en soi, mais différent | Moyenne des 4 mêmes jours (`dashboard_screen.dart:411-416`). Ce n'est pas le même chiffre que dans « Objectifs du jour » (sources différentes). |
| **Vue d'ensemble** › « Ce mois-ci » et tendance | Juste, avec un biais | Mêmes jours que le mois d'avant : bonne méthode (`SalesAnalytics.php:59-60`). Mais la journée en cours compte entière : en baisse pendant la journée. |
| **Vue d'ensemble** › « Fin de mois prévue » | Faux en début de mois | Ventes du mois ÷ jour du mois × jours du mois, **aujourd'hui compris même sans vente encore** (`SalesAnalytics.php:104`). Voir 3.2-A. |
| **Vue d'ensemble** › « Moyenne par jour », « Meilleur jour » | Juste | Seulement les jours de vente ; meilleur jour sur 8 semaines (`SalesAnalytics.php:117`, `:153-164`). |
| **Vue d'ensemble** › « 12 derniers mois », « Par catégorie (12 mois) » | Texte trompeur | En fait **13 mois** (le mois en cours + les 12 d'avant, `SalesAnalytics.php:32`). Les Tableaux des ventes en montrent 12 (`SalesTable.php:189`) et les Saisons 365 jours. Trois totaux différents pour « 12 mois ». |
| **Pour décider** › objectif du mois | Faux le dernier jour, biaisé avant | « Vendre X par jour pendant les N jours qui restent » ne compte pas aujourd'hui (`SalesReport.php:128-134`). Voir 3.2-A. |
| **Pour décider** › « Cette semaine » | Juste, avec un biais | Mêmes jours que la semaine d'avant, journée en cours comprise. Le texte « dont X à vérifier, pas encore compté sur l'Accueil » est honnête. |
| **Produits** (liste, tendance, « vendus en 12 mois ») | Faux pour la vente au poids ; texte trompeur | Grammes additionnés aux pièces (`SalesAnalytics.php:77`). « Nouveau ce mois-ci » s'affiche aussi pour un vieux produit pas vendu les mêmes jours du mois dernier (`analytics_screen.dart:242`). |
| **Objectifs du jour** › proposition | Juste | Moyenne des 4 mêmes jours qui ont des ventes. Les produits vendus moins d'un jour sur deux et ceux au poids sont écartés. Produits retenus jusqu'à 70 % des ventes, de 3 à 8 produits (`TeamGoalController.php:67-108`). |
| **Objectifs du jour** › « Soit X chacun (N serveurs) » | Faux avec les coupures | Compte les **créneaux** du planning, pas les **personnes** (`TeamGoalController.php:188-190`). Voir 3.2-B. |
| **Objectifs du jour** › répartition entre serveurs | Juste pour un jour ; injuste pour une semaine | Le total est exact (reste tiré au hasard, `TeamGoalController.php:329-351`). Pour la semaine, celui qui travaille 1 jour reçoit autant que celui qui en travaille 6. |
| **Objectifs du jour** › suivi pendant le service | Juste | Pas de double comptage (voir partie 1). La part de chaque serveur ne bouge qu'avec la caisse ou les tables, jamais avec le comptage de fin de service. |
| **Objectifs du jour** › « produits à pousser » | Juste, à expliquer | Écart ÷ 3 produits ÷ prix TTC (`TeamGoalController.php:269-281`). La marge est montrée, mais le calcul se fait sur le prix. |
| **Comparer et agir** › comparaisons | Juste | Même nombre de jours pour une période en cours ; « moyenne des 4 » divise seulement par les périodes qui ont des ventes (`SalesReport.php:47-64`). |
| **Comparer et agir** › « 5 desserts de plus » | Faux pour la vente au poids ; trop optimiste | Prix moyen d'un dessert = montant ÷ quantité, grammes compris (`SalesReport.php:211`, `:409-414`). × 30 jours même si le café ouvre 26 jours (`SalesReport.php:218`). |
| **Comparer et agir** › « jour le plus faible » | Juste (approximation dite) | Écart × 4 semaines (`SalesReport.php:199`). |
| **Types et saisons** | Juste, sauf vente au poids et familles | Moyennes par jour de vente : bonne méthode. Grammes comptés comme des pièces (`SalesSeasons.php:62`). Familles mal rangées (3.1-D). |
| **Marges** | Faux pour un café sans recette ; juste sinon | Remises partenaires retirées, produits sans recette estimés au taux de leur famille, charges réparties sur les jours attendus : bien. Mais si **aucune** recette n'existe, la marge vaut 0 (`ProfitReport.php:61-80`). Voir 3.1-C. |
| **Classement de la carte** | Juste, deux réserves | Méthode classique, famille par famille, sans la vente au poids : bien. Mais les remises partenaires **ne sont pas** retirées (`MenuMatrix.php:46`), alors que « Marges » les retire. Et les familles sont mal rangées (3.1-D). |
| **Décisions à confirmer** › hausse de prix | Juste, gain optimiste | La hausse dépasse 10 % pour tout prix sous 1 DT (`WeeklyDecisions.php:59-62`). Le gain suppose qu'on vend autant après la hausse. |
| **Décisions** › produit à mettre en avant | À vérifier | « 1 vente de plus sur 4 » est une hypothèse, mais elle est dite. Ventes par semaine fausses pour un café récent (3.2-D). |
| **Décisions** › fuite | Juste | Valeur au coût d'achat ÷ 4 semaines. |
| **Décisions** › charge en hausse | Fausses alertes possibles | Les factures STEG et SONEDE arrivent tous les 2 mois : la charge passe de 0 à tout, puis l'inverse (`WeeklyDecisions.php:158-163`). |
| **Calendrier tunisien** | Faux pendant l'événement | Un événement **en cours** (Ramadan commencé, vacances) n'apparaît **nulle part** (`TunisianCalendar.php:81-83`). Il compte aussi ses propres ventes (encaissé, remises non retirées, `TunisianCalendar.php:161`). |
| **Tableaux des ventes** (et export Excel) | Juste, sauf vente au poids | Sous-totaux et moyennes sur les jours ouverts : bien. Grammes additionnés aux pièces dans le total d'une catégorie (`SalesTable.php:97`, `:115-120`). |
| **Anti-fuite** (pour les décisions) | Juste | Écart compté seulement entre deux comptages ; un surplus de caisse n'efface pas un manque (`LeakAnalyzer.php:149`). |

---

## 3. Erreurs trouvées

### 3.1 Critiques (à corriger avant de valider)

**A. Le chiffre d'affaires n'est pas le même d'un écran à l'autre.**
- *Ce qui se passe.* Il y a trois définitions :
  - **Accueil** : ventes **validées**, argent encaissé, **moins** les remises partenaires (`DashboardStats.php:24`, `:37`).
  - **Analyses** (vue d'ensemble, produits, comparer, saisons, tableaux, objectifs) : ventes validées **et à vérifier**, somme des lignes vendues, remises **non** retirées (`SalesAnalytics.php:36`, `SalesReport.php:286`, `TeamGoalController.php:240`).
  - **Calendrier tunisien** : encaissé, validé, remises non retirées (`TunisianCalendar.php:161`).
- *Exemple chiffré.* Un samedi : 2 000 DT vendus, dont 150 DT de remise partenaire, et une clôture de 300 DT pas encore vérifiée. L'Accueil affiche 1 550 DT. Les Analyses affichent 2 300 DT. L'objectif de samedi prochain sera d'environ 1 550 DT sur l'Accueil et d'environ 2 300 DT dans « Objectifs du jour ». L'équipe reçoit deux objectifs différents pour le même jour.
- *Correction.* Une seule fonction « chiffre d'affaires », utilisée partout. Pour décider : ventes TTC **moins** les remises partenaires. Le « à vérifier » est montré à part (« + X à vérifier »), jamais mélangé. L'Accueil et « Objectifs du jour » prennent la même base.

**B. Les ventes au poids sont comptées en grammes dans les analyses.**
- *Ce qui se passe.* À la caisse, une vente au poids est enregistrée en grammes (`RegisterSales.php:260`). Le Classement de la carte et les Objectifs les écartent. Mais la Vue d'ensemble, les Produits, Comparer et agir, les Saisons et les Tableaux additionnent ces grammes comme des pièces (`SalesAnalytics.php:77` et `:88`, `SalesReport.php:299`, `SalesSeasons.php:62`, `SalesTable.php:97`).
- *Exemple chiffré.* Un salon de thé vend en un jour 40 croissants (40 DT) et 3 kg de pâtisseries à 45 DT le kilo (135 DT). Le tableau « Pâtisseries » affiche 3 040 vendus. La piste « 5 plats de plus » calcule un prix moyen de 175 DT ÷ 3 040 = **0,058 DT** par pièce. Elle annonce « +8,6 DT par mois » au lieu d'environ 870 DT.
- *Correction.* Partout, mettre les ventes au poids à part : en kg dans les quantités, et les sortir des prix moyens « par pièce ». Il suffit de reprendre le filtre déjà présent dans `TeamGoalController.php:249`.

**C. « Marges » montre une marge de 0 et une perte quand aucune recette n'est saisie.**
- *Ce qui se passe.* Sans aucune recette, il n'y a aucun taux à copier. Le coût devient « inconnu », puis il est compté comme 0 dans les totaux (`ProfitReport.php:67-80`, `:111`). L'écran affiche « Marge sur les produits : 0 DT » puis « Il manque … ». Le message dit « leur marge est estimée » (`ProfitReport.php:136`), ce qui est faux dans ce cas.
- *Exemple chiffré.* Café neuf : 30 000 DT de ventes HT, 12 000 DT de charges, aucune recette. Écran : « Marge 0 DT · Il manque 12 000 DT ». La vraie marge d'un café tourne plutôt autour de 18 000 à 21 000 DT, donc il reste de l'argent.
- *Correction.* Sans aucune recette, ne pas afficher de marge ni de résultat. Écrire plutôt : « Ajoutez les recettes de vos 5 produits les plus vendus pour voir votre marge ». On peut aussi proposer un taux par défaut, clairement affiché (par exemple 70 % pour les boissons et 60 % pour la cuisine, à confirmer par le propriétaire).

**D. Beaucoup de catégories tunisiennes sont rangées dans « Autres », et d'autres dans la mauvaise famille.**
- *Ce qui se passe.* La famille se devine d'après des mots-clés (`SalesTable.php:29-32`, `:39-54`). J'ai vérifié en lançant la fonction :
  - **Couscous, Ojja, Lablabi, Brik, Kafteji, Makloub, Fricassé, Mlawi, Chapati, Baguette farcie, Omelettes, Glaces, Viennoiseries, Formules midi, Spécialités tunisiennes** → « Autres ».
  - **Café gourmand, Barbecue, Bar à salades** → « Boissons » (à cause des mots « café » et « bar »).
- *Exemple chiffré.* Un restaurant fait 40 % de son chiffre en « Couscous » et « Ojja ». La part cuisine affichée est 40 points trop basse. Dans le Classement de la carte, le couscous est comparé aux chichas (famille « Autres ») au lieu des autres plats. Il peut donc être classé « vedette » ou « à retirer » à tort.
- *Correction.* Laisser le gérant choisir la famille de chaque catégorie (Cuisine / Boissons / Autres), une fois, dans la carte. Garder les mots-clés seulement comme proposition, et ajouter les mots tunisiens courants.

### 3.2 Importantes

**A. La journée en cours compte comme une journée entière (déjà signalé, pas encore corrigé).**
- *Ce qui se passe.* La prévision de fin de mois est « ventes du mois ÷ jour du mois × jours du mois », aujourd'hui compris (`SalesAnalytics.php:104`). L'objectif du mois divise par les jours qui restent **sans compter aujourd'hui** (`SalesReport.php:128-134`).
- *Exemple chiffré.*
  - Le 2 du mois à 15 h, avec 1 500 DT vendus le 1er : prévision 1 500 ÷ 2 × 31 = **23 250 DT**, au lieu d'environ 46 500 DT.
  - Le 31 : « Vendre 0 DT par jour pendant les 0 jours qui restent », alors que la journée n'est pas finie.
  - Le 30 : il reste 2 jours (le 30 et le 31), mais tout le manque est demandé sur 1 seul jour.
- *Correction.* Calculer le rythme sur les jours terminés. Compter aujourd'hui dans les jours qui restent tant que la journée n'est pas clôturée.

**B. Les serveurs en coupure sont comptés deux fois.**
- *Ce qui se passe.* Pour « Soit X chacun », l'écran compte les créneaux du planning, pas les personnes (`TeamGoalController.php:188-190`). Ailleurs, les serveurs sont bien comptés une fois par personne (`TeamGoalController.php:305-319`).
- *Exemple chiffré.* 2 serveurs, chacun midi et soir (4 créneaux), objectif de 40 cafés. L'écran affiche « Soit 10 chacun (4 serveurs) » au lieu de 20 chacun pour 2 serveurs.
- *Correction.* Compter les personnes différentes, comme dans `servers()`. Utiliser le même arrondi partout : `ceil` dans `TeamGoalController.php:196`, mais `round` dans `SalesAnalytics.php:241`.

**C. Le « jour » n'est pas le même partout après minuit.**
- *Ce qui se passe.* La caisse et les objectifs utilisent le **jour de travail** du café : avant l'heure de fin de journée, on est encore « hier » (`Cafe.php:391-397`, `TeamGoalController.php:34`). L'Accueil et les Analyses prennent la date du calendrier (`DashboardController.php:237`, `AnalyticsController.php:126` et `:141`, `dashboard_screen.dart:406`).
- *Exemple chiffré.* Café ouvert jusqu'à 2 h. À 0 h 30, l'Accueil affiche « 0 DT aujourd'hui » et 0 % de l'objectif. Les ventes de 0 h à 2 h sont pourtant enregistrées sur la veille.
- *Correction.* Utiliser partout le jour de travail du café.

**D. Les gains des décisions sont calculés sur 90 jours, même pour un café ouvert depuis 3 semaines.**
- *Ce qui se passe.* Les ventes par semaine = ventes ÷ (90 ÷ 7), quel que soit l'âge du café (`WeeklyDecisions.php:46`).
- *Exemple chiffré.* Café ouvert depuis 21 jours, 60 cappuccinos vendus. L'écran dit « ≈ 4,7 par semaine » au lieu de 20. Le gain annoncé est donc 4 fois trop petit, et le texte « Vendus en 90 jours » est faux.
- *Correction.* Diviser par les semaines où le café a vraiment vendu, et l'écrire (« Vendus en 21 jours »).

**E. Les charges facturées tous les 2 mois déclenchent de fausses alertes.**
- *Ce qui se passe.* Le mois dernier est comparé à la moyenne des 3 mois d'avant, toujours divisée par 3 (`WeeklyDecisions.php:158-163`). Les factures STEG et SONEDE arrivent tous les 2 mois. Un café de 2 mois n'a pas 3 mois d'historique.
- *Exemple chiffré.* STEG : 0, 600, 0, puis 600 DT. Moyenne = 200 DT, hausse = 400 DT. L'écran affiche « Vérifier la charge Électricité », alors que rien n'a changé.
- *Correction.* Comparer avec le même mois de l'an dernier, ou une moyenne sur 6 mois. Ne diviser que par les mois où la charge existe. Marquer les charges « tous les 2 mois ».

**F. Le Ramadan en cours disparaît du calendrier, et l'effet de l'Aïd est mal mesuré.**
- *Ce qui se passe.* Un événement déjà commencé n'est ni « à venir », ni « passé » (`TunisianCalendar.php:81-83`). L'effet de l'Aïd est comparé aux 4 semaines d'avant, c'est-à-dire au Ramadan (`TunisianCalendar.php:120`). En 2025, le Ramadan finit le 30 mars, jour de l'Aïd (`TunisianCalendar.php:22`).
- *Exemple chiffré.* Le 20 février 2027, en plein Ramadan, l'écran ne montre pas le Ramadan, alors que c'est le moment où le gérant en a le plus besoin.
- *Correction.* Ajouter une rubrique « En ce moment ». Mesurer l'effet de l'Aïd par rapport aux 4 semaines **avant le Ramadan**. Le 30 mars 2025 n'est plus compté dans le Ramadan.

**G. Pendant le Ramadan, les objectifs du jour ne le savent pas.**
- *Ce qui se passe.* L'objectif est la moyenne des 4 mêmes jours précédents (`TeamGoalController.php:57-60`).
- *Exemple chiffré.* Café qui vend 1 200 DT le jeudi hors Ramadan et 500 DT en journée pendant le Ramadan. Premier jeudi du Ramadan : objectif 1 200 DT, impossible. Premier jeudi après l'Aïd : objectif d'environ 500 DT, trop facile.
- *Correction.* Pendant le Ramadan et les 2 semaines après, prendre les mêmes jours de la période comparable (Ramadan de l'an dernier, ou les jours déjà passés de ce Ramadan), et le dire.

**H. Il peut y avoir un double comptage entre caisse, comptage, photo et import.**
- *Ce qui se passe.* Le contrôle des doublons se fait seulement sur le **même nom de caisse** (`CashClosureRepository.php:36`). La caisse Mhasbi s'appelle « Caisse » (`RegisterSales.php:27`) ; un comptage s'appelle « Service » par défaut (`ClosureController.php:139`). L'import d'historique ne remplace que les journées « Historique » (`SalesHistoryImport.php:112`).
- *Exemple chiffré.* Un samedi est vendu à la caisse Mhasbi (2 000 DT). Le gérant fait aussi « compter les ventes » ce soir-là, ou importe un fichier Excel qui contient ce samedi. Le samedi compte 4 000 DT partout, stock compris.
- *Correction.* Prévenir (ou refuser sans confirmation) une deuxième source pour un jour qui a déjà des ventes de caisse. À l'import, refuser les jours qui ont déjà des ventes réelles, ou les montrer avant d'importer.

**I. Le Classement de la carte et « Marges » ne donnent pas la même marge pour un même plat.**
- *Ce qui se passe.* « Marges » retire les remises partenaires (`ProfitReport.php:37-42`). Le Classement de la carte ne les retire pas (`MenuMatrix.php:46`, `:59`). Les Décisions utilisent le Classement.
- *Exemple chiffré.* Un café fait 10 % de remise partenaire sur la moitié de ses ventes de cappuccino. Le cappuccino affiche environ 5 % de marge en plus dans le Classement que dans « Marges ».
- *Correction.* Utiliser le même calcul de prix HT net dans les deux écrans.

**J. L'évolution de l'Accueil peut montrer une fausse baisse avec la caisse Mhasbi.**
- *Ce qui se passe.* La vente du jour de la caisse est validée dès le premier ticket. Avec un seul service au planning, la journée est jugée « complète » tout de suite (`DashboardStats.php:129-139`).
- *Exemple chiffré.* À 11 h, 300 DT vendus contre 1 500 DT le même jour la semaine dernière. L'Accueil affiche « −80 % ».
- *Correction.* Pour la caisse Mhasbi, considérer la journée complète seulement après « Finir ma journée », ou après l'heure de fin de journée.

### 3.3 À améliorer

1. **« Petite hausse » de plus de 10 %.** Pour un prix sous 1 DT, la hausse proposée dépasse la limite de 10 % : 0,800 → 0,900 DT (+12,5 %), 0,500 → 0,600 DT (+20 %) (`WeeklyDecisions.php:59-62`). Le gain suppose aussi qu'aucun client ne part. Arrondir à 50 millimes pour les petits prix. Écrire « si les ventes restent les mêmes ».
2. **Objectif de la semaine partagé à parts égales.** Celui qui travaille 1 jour reçoit autant que celui qui en travaille 6 (`TeamGoalController.php:167-168`, `:329-351`). Partager selon le nombre de jours, ou d'heures, de chacun.
3. **Part de chaque serveur à 0 % en mode comptage.** Le suivi par personne vient seulement des tickets et des commandes (`TeamGoalController.php:377-380`). Avec le comptage de fin de service, l'écran « Ma part » reste à 0. Le dire, ou cacher « Ma part » dans ce mode.
4. **« 5 desserts de plus par jour × 30 jours »** (déjà signalé). Utiliser le nombre réel de jours de vente par mois (`SalesReport.php:218`, `:221`).
5. **« 12 mois » qui en font 13** (`SalesAnalytics.php:32`, `analytics_screen.dart:189`, `analytics_tiles.dart:131`, `:290`). Choisir une seule fenêtre de 12 mois pour toutes les analyses.
6. **« Nouveau ce mois-ci »** affiché pour un produit ancien qui n'a pas été vendu les mêmes jours du mois dernier (`SalesAnalytics.php:121`, `:133`). Vérifier les 12 mois avant de dire « nouveau ».
7. **Ancien calcul d'objectifs encore présent.** `SalesAnalytics::goals()` (`SalesAnalytics.php:199-261`) est toujours calculé, mais aucun écran ne l'affiche plus. Il a d'autres règles d'arrondi. Le supprimer pour éviter deux vérités.
8. **Import d'historique.** Les quantités sont arrondies à l'entier : 1,5 kg devient 2, et 0,4 est ignoré (`SalesHistoryImport.php:68`). Sans colonne « prix », le prix d'aujourd'hui est appliqué au passé (`SalesHistoryImport.php:92`). L'écrire à la fin de l'import.
9. **Coût d'une recette au gramme arrondi au millime** (`AccountingReport.php:322`, utilisé dans `ProfitReport.php:44`). Pour un produit à 3,4 millimes le gramme, l'erreur atteint 12 %. Garder les décimales avant de multiplier par les grammes.
10. **Le texte « Pas encore de ventes validées »** dans Objectifs (`team_goals_screen.dart:466`) alors que les ventes « à vérifier » sont comptées. Écrire « Pas encore de ventes ».
11. **Les produits sans recette restent hors du Classement de la carte**, et la « part normale » d'une famille se calcule sans eux (`MenuMatrix.php:53-56`, `:79`). Si la moitié de la carte n'a pas de recette, le classement est faussé. Afficher « classement fiable à X % » selon la part des ventes avec recette.

---

## 4. Préconisations en 3 temps

### Tout de suite (petits travaux, avant de valider)
1. **Ventes au poids à part** dans la Vue d'ensemble, les Produits, Comparer et agir, les Saisons et les Tableaux (affichées en kg, hors prix moyens « par pièce »). Reprendre le filtre de `TeamGoalController.php:249`.
2. **« Marges » sans aucune recette** : pas de marge ni de résultat affichés, mais le message « Ajoutez vos 5 recettes les plus vendues ». Corriger aussi le message « marge estimée ».
3. **Compter les serveurs par personne** (`TeamGoalController.php:188-190`) et utiliser un seul arrondi.
4. **Afficher l'événement en cours** dans le Calendrier tunisien (Ramadan, vacances).
5. **Rythme sur les jours terminés** pour la fin de mois prévue et l'objectif du mois ; compter aujourd'hui dans les jours qui restent.

### Ensuite (travaux moyens)
6. **Une seule définition du chiffre d'affaires** (TTC moins remises, « à vérifier » à part), utilisée par l'Accueil, les Analyses, le Calendrier et les Objectifs. L'objectif du jour devient le même partout.
7. **Familles choisies par le gérant** pour chaque catégorie, avec les plats tunisiens courants proposés.
8. **Jour de travail du café partout**, Accueil compris.
9. **Garde-fou contre le double comptage** : avertir quand un jour a déjà des ventes de caisse, et à l'import.
10. **Décisions** : semaines réellement ouvertes, charges facturées tous les 2 mois, même prix net (remises retirées) dans le Classement et dans « Marges ».

### Plus tard (plus gros travaux)
11. **Objectifs adaptés au calendrier tunisien** : Ramadan, après l'Aïd, vacances.
12. **Objectif de la semaine partagé selon les jours travaillés**, et suivi par personne aussi en mode comptage (le serveur choisi au comptage).
13. **Coût des recettes daté** (coût du mois concerné, pas celui d'aujourd'hui) et décimales gardées au gramme.
14. **Tests automatiques** pour : vente au poids dans chaque analyse, café sans recette, serveurs en coupure, Ramadan en cours, remise partenaire dans le Classement, jour après minuit.

---

## 5. Contrôles à faire à la main avant de valider

Faites ces contrôles sur un café de test, avec une calculatrice. Cochez quand le chiffre est juste.

**Chiffre d'affaires**
- [ ] Vendre 3 cafés à 2 DT à la caisse. Vérifier que l'Accueil, la Vue d'ensemble et « Comparer et agir › Jour » affichent tous 6 DT.
- [ ] Ajouter un passage partenaire avec 1 DT de remise. Noter le chiffre de chaque écran. Ils doivent rester identiques entre eux.
- [ ] Envoyer une clôture par photo sans la valider. Vérifier que l'écran dit « à vérifier » et que ce montant n'est pas mélangé au chiffre principal.

**Journée en cours et fin de mois**
- [ ] Le 2 du mois, avant toute vente : la « Fin de mois prévue » doit ressembler aux ventes du 1er × 31, et non à moitié moins.
- [ ] Le dernier jour du mois : « Vendre X par jour » ne doit pas afficher 0 si l'objectif n'est pas atteint.

**Vente au poids (salon de thé)**
- [ ] Vendre 1 kg de gâteau au poids et 2 croissants. Dans Produits et Tableaux, le gâteau doit apparaître en kg, et non « 1 000 vendus ».
- [ ] La piste « desserts » ou « plats » ne doit pas annoncer un prix moyen de quelques millimes.

**Marges**
- [ ] Sur un café sans aucune recette, « Marges » ne doit pas afficher « Marge 0 DT · Il manque … ».
- [ ] Ajouter une recette à un produit. Calculer à la main : prix HT − coût de la recette. Comparer avec « Marges » et avec « Classement de la carte » : même chiffre.

**Familles**
- [ ] Créer les catégories « Couscous », « Ojja », « Café gourmand ». Vérifier dans quelle famille chacune apparaît (Cuisine, Boissons ou Autres).

**Objectifs et serveurs**
- [ ] Mettre au planning 2 serveurs, chacun midi et soir. L'objectif doit dire « 2 serveurs », pas 4.
- [ ] Valider un objectif de 10 cafés, partagé entre 3 serveurs. Total des parts = 10 (4 + 3 + 3).
- [ ] Vendre 2 cafés à la caisse pendant le service. L'objectif passe à « 2 sur 10 » tout de suite, et pas à 4 après « Finir ma journée ».
- [ ] Prendre une commande à table et la valider. Elle compte une seule fois dans l'objectif et dans la part du serveur.

**Après minuit (café ouvert tard)**
- [ ] À 0 h 30, vendre un café. Vérifier sur quel jour il apparaît sur l'Accueil, dans les Analyses et dans les Objectifs : le même partout.

**Double comptage**
- [ ] Un jour déjà vendu à la caisse, faire aussi un « comptage des ventes ». L'application doit prévenir, et non doubler le chiffre.
- [ ] Importer un fichier Excel qui contient un jour déjà vendu à la caisse. Même contrôle.

**Calendrier et décisions**
- [ ] Mettre la date du téléphone en plein Ramadan : le Calendrier tunisien doit montrer le Ramadan « en cours ».
- [ ] Pour un produit à 0,800 DT proposé à la hausse : vérifier le nouveau prix et le pourcentage de hausse.
- [ ] Saisir une facture STEG un mois sur deux : la décision « charge en hausse » ne doit pas apparaître pour cette raison seule.

**Cas limites**
- [ ] Café neuf sans aucune vente : aucun écran ne plante, et chaque écran affiche un message clair.
- [ ] Un seul jour de ventes : la moyenne par jour = ce jour, et aucun « % d'évolution » n'est affiché.
