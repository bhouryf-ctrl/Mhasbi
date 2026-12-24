# Évaluation de la partie « Service » de Mhasbi

Date : 24 décembre 2026. Version du code lue : commit `f3f80ee`.

Ce qui a été regardé : la caisse, les commandes à table et par QR code, le comptage des ventes, la photo du ticket Z, l'argent de la caisse, la fin de service (ce qui reste et la casse), « Finir ma journée », les pourboires, les crédits clients, les objectifs de l'équipe, l'écran de l'employé et le mode sans réseau.

Comment : lecture du code (serveur Symfony et application Flutter), puis lancement des tests existants. Aucun fichier de code n'a été modifié.

Tests lancés : `TillTest`, `ExpressOrderTest`, `StockLoopTest`, `EveningSummaryTest`, `LeakTest`, `CafeSheetsTest`, `HrDailyToolsTest`, `BackOfficeAndRulesTest`, `PartnersTest`, `SecurityTest`. Résultat : **89 tests, 996 vérifications, tous réussis.** Les tests ne couvrent pas les cas qui posent problème plus bas : la nuit après minuit, le réseau qui coupe pendant une commande à table, le mode « Salle et caisse » avec l'argent des deux côtés, plusieurs services comptés le même jour.

---

## 1. Avis global

**Avis : validable avec réserves pour le mode « Caisse » seul. Pas encore validable pour les modes « Salle et caisse », « Tables » et « Comptage » dans un café qui ferme après minuit.**

**Note : 6,5 / 10**

Ce qui est solide :
- Les prix viennent toujours de la carte, jamais du téléphone. Un serveur ne peut pas changer un prix.
- Les numéros de ticket se suivent sans trou ni doublon : l'établissement est verrouillé pendant la vente.
- Un ticket annulé reste visible, barré, avec qui l'a annulé et quand. Seul le gérant peut annuler.
- Le stock sort par les recettes dès la vente, et il est rendu quand on annule.
- En caisse, une vente faite sans réseau attend sur le téléphone. Renvoyée, elle ne fait qu'un seul ticket.
- La caisse attendue tient compte du fond de caisse, des sorties d'argent, des remises partenaires et des crédits remboursés en espèces.
- La fin de service (verres, chichas, casse) refuse un double envoi.

Ce qui empêche de valider sans réserve :
1. **La nuit après minuit est mal gérée.** Par défaut, la journée s'arrête à minuit. Plusieurs écrans prennent la date du calendrier au lieu de la journée de vente. Une soirée qui finit à 2 h du matin, surtout pendant le Ramadan, est coupée en deux.
2. **En « Salle et caisse », l'écart de caisse est faux tous les jours.** L'argent payé aux tables tombe dans le même tiroir, mais on ne compte que la vente « Caisse ».
3. **Une table servie mais pas encore payée compte comme de l'argent en caisse.** Le soir, la caisse attendue est trop haute, et l'écart affiche un manque.
4. **Une commande à table peut être enregistrée deux fois** si le réseau est lent : il n'y a aucune protection contre le double envoi.
5. **Le serveur voit le total des espèces du jour sur l'écran de caisse** avant de compter le tiroir. Le comptage « à l'aveugle » ne sert plus à rien.

---

## 2. Grille par mode de vente et par étape

Légende : ✅ juste · ⚠️ problème · ❌ manque

### Mode « Caisse »

| Étape | État | Ce qu'on constate |
|---|---|---|
| Ouverture (fond de caisse) | ✅ | Fond de caisse réglé par le propriétaire, repris au comptage |
| Prise de commande | ✅ | Un appui par article ; vente au poids possible |
| Espèces, avec monnaie à rendre | ✅ | Refus si la somme reçue est trop petite ; la monnaie s'affiche |
| Carte, D17 | ✅ | Comptés « en banque », pas dans le tiroir |
| Crédit client (« kredi ») | ✅ | Nom obligatoire, plafond, remboursement noté ; un remboursement en espèces s'ajoute à la caisse attendue |
| Changer le moyen de paiement | ⚠️ | Le serveur change ses propres tickets du jour, mais seul le **dernier** changement est gardé |
| Annulation | ⚠️ | Gérant seul, ticket gardé et barré ; mais **le motif n'est pas obligatoire**, et on peut annuler un ticket d'un jour déjà clôturé |
| Remboursement partiel (un article) | ❌ | Impossible : on annule tout le ticket |
| Ticket imprimé | ✅ | 80 mm, TVA par taux, mention « Ticket non fiscal » (Mhasbi n'est pas homologué NACEF) |
| Réseau coupé, puis renvoi | ✅ / ⚠️ | Coupure franche : la vente attend et ne compte qu'une fois. Réseau lent (pas de réponse en 45 s) : un nouvel appui crée **un second ticket** |
| Plusieurs serveurs en même temps | ✅ / ⚠️ | Les numéros restent justes ; mais chaque vente recalcule toute la journée, donc ça ralentit en plein rush |
| Fin de service, comptage du tiroir | ⚠️ | Le serveur voit déjà le total des espèces du jour avant de compter |
| Journée après minuit | ✅ / ⚠️ | La caisse suit bien la « journée de vente », mais il faut que le propriétaire règle l'heure de fin (0 h par défaut) |

### Mode « Tables / QR code »

| Étape | État | Ce qu'on constate |
|---|---|---|
| Commande du client par QR | ✅ | Prix de la carte, articles cachés refusés, position GPS vérifiée si réglée, 5 commandes en attente au plus par table |
| Alerte au serveur | ✅ | Son, vibration et badge toutes les 12 secondes |
| Validation dans les 15 minutes | ✅ | Sinon la commande expire, et le client le voit |
| Commande prise par le serveur | ⚠️ | Pas de protection contre le double envoi ; ne marche pas sans réseau |
| « Servie · espèces » | ⚠️ | Le bouton dit « espèces », mais la commande n'est **pas marquée payée** : elle reste sur l'addition |
| Addition et addition partagée | ✅ / ⚠️ | Les parts doivent faire le total exact, en une seule fois. Un client ne peut pas payer sa part et partir avant les autres |
| Crédit client à table | ❌ | Seulement espèces, carte ou D17 |
| Table servie, pas encore payée | ⚠️ | Comptée comme des espèces déjà en caisse |
| Client parti sans payer | ❌ | Aucun moyen de le noter (« impayé ») |
| Retirer un seul plat après validation | ❌ | Le gérant doit annuler toute la commande et la reprendre |
| Changer ou réunir des tables | ❌ | Pas prévu |
| Changer le moyen de paiement | ⚠️ | Un serveur peut changer celui de **n'importe quelle** commande du jour, pas seulement les siennes |
| Liste « aujourd'hui » après minuit | ⚠️ | Elle repart à zéro à minuit (date du calendrier) |

### Mode « Salle et caisse » (les deux)

| Étape | État | Ce qu'on constate |
|---|---|---|
| Ventes enregistrées | ✅ | Deux ventes du jour séparées : « Caisse » et « Commandes à table » |
| Comptage du tiroir | ⚠️ **grave** | « Finir ma journée » ne compte que la vente « Caisse ». L'argent des tables est dans le tiroir mais n'est pas attendu, donc l'écart est faux |
| Numéros de ticket | ⚠️ | Deux séries de numéros : un « n°000012 » existe en caisse et à table |

### Mode « Comptage des ventes en fin de journée »

| Étape | État | Ce qu'on constate |
|---|---|---|
| Feuille de comptage | ✅ | Articles par catégorie, + / −, brouillon gardé sur le téléphone, retour arrière possible |
| Comptage par un employé | ✅ | Envoyé au gérant, qui vérifie avant que le stock bouge |
| Double envoi | ✅ | Refusé (même service, même jour) |
| Paiements par carte | ❌ | Tout est compté en espèces. Si des clients paient par carte, l'écart affiche un faux manque |
| Date du comptage après minuit | ⚠️ **grave** | Le téléphone prend la date du calendrier : la soirée est enregistrée sur le lendemain |
| Deux services (Matin, Soir) | ⚠️ | « Finir ma journée » ne propose de compter l'argent que du premier |

### Étapes communes

| Étape | État | Ce qu'on constate |
|---|---|---|
| Photo du ticket Z, lecture | ✅ | Lecture automatique, vérification des totaux, validation avec confirmation si les chiffres ne collent pas |
| Ce qui reste et la casse | ✅ / ⚠️ | Casse notée en perte, double envoi refusé ; mais la date est celle du calendrier (problème après minuit), et l'employé voit la valeur en dinars des écarts |
| Pertes hors service | ✅ | Réservées au gérant |
| Pourboires | ✅ / ⚠️ | Partage selon les heures ou à parts égales, chacun voit sa part ; avec le réglage « au serveur », celui qui compte la caisse prend **tout** le pot |
| « Finir ma journée » | ⚠️ | Les étapes sont claires, mais certaines sont mal cochées après minuit et en « Salle et caisse » |
| Objectifs de l'équipe pendant le service | ✅ | Progression en direct (tickets et commandes, clos ou non), part de chaque serveur ; montants cachés à ceux qui ne doivent pas voir l'argent |
| Écran de l'employé | ✅ | Seulement ses outils : commandes, caisse, comptage, fin de journée |

---

## 3. Erreurs et risques

### Critiques (à corriger avant de valider)

**C1. La nuit après minuit coupe la soirée en deux**
- Ce qui se passe : l'heure de fin de journée est à minuit par défaut (`backend/src/Entity/Cafe.php:78`). En plus, plusieurs endroits prennent la date du calendrier au lieu de la journée de vente :
  - le comptage des ventes sur le téléphone (`mobile/lib/screens/count_screen.dart:71`) et sur le serveur (`backend/src/Controller/Api/ClosureController.php:131`) ;
  - les ventes de caisse et des tables à « ne pas recompter » (`ClosureController.php:102` et `:118`) ;
  - la fin de service, casse comprise (`backend/src/Controller/Api/StockController.php:156`) ;
  - la liste des commandes du jour (`backend/src/Controller/Api/OrderController.php:32`) ;
  - « Ma journée » et le résumé (`DayController.php:18`, `SummaryController.php:19`).
- Exemple : un café ferme à 2 h en Ramadan, avec la fin de journée réglée à 4 h. À 1 h 30, le serveur compte la soirée : elle est enregistrée sur le lendemain. « Finir ma journée » dit « aucune vente enregistrée », et l'étape « ce qui reste et la casse » reste à faire. Avec la fin de journée laissée à minuit, les tickets de 23 h 50 et de 0 h 10 tombent sur deux jours différents.
- Correction : mettre 4 h par défaut et le demander à l'inscription. Partout, utiliser `cafe.businessDay()` côté serveur. Côté téléphone, prendre la journée envoyée par le serveur (`businessDate` de `/api/till` ou `date` de `/api/day/finish`).

**C2. En « Salle et caisse », l'argent des tables n'est pas compté**
- Ce qui se passe : l'étape « Argent de la caisse » prend d'abord la vente « Caisse » (`backend/src/Controller/Api/FinishDayController.php:62-64`). La vente « Commandes à table » a ses propres espèces attendues, mais personne ne la compte.
- Exemple : 300 DT en espèces à la caisse et 200 DT en espèces aux tables. Le tiroir contient 500 DT. Mhasbi attend 300 DT et affiche « écart de +200 DT ». Le lendemain, même chose. Le gérant finit par ignorer les écarts, et un vrai manque passe inaperçu.
- Correction : en « Salle et caisse », calculer une seule caisse attendue (espèces de la caisse + espèces des tables) et faire un seul comptage, ou demander un comptage par vente.

**C3. Une table servie mais pas payée compte comme des espèces en caisse**
- Ce qui se passe : une commande validée sans moyen de paiement est comptée « espèces » (`backend/src/Entity/TableOrder.php:258` et `:351`). La vente du jour l'ajoute à la caisse attendue (`backend/src/Service/Orders/ExpressOrders.php:375-379`).
- Exemple : à la fermeture, la table 4 (45 DT) n'a pas encore réglé, ou elle est partie sans payer. La caisse attendue compte 45 DT de trop, et l'écart affiche « −45 DT ». On accuse le serveur pour rien, ou on prend l'habitude d'ignorer l'écart.
- Correction : ne compter dans la caisse attendue que ce qui est **payé** (`paidAt` renseigné, ou paiement indiqué avec « Servie »). Montrer à part la liste « Tables pas encore réglées », avec un bouton « Impayé » qui garde une trace.

**C4. Une commande à table peut être enregistrée deux fois**
- Ce qui se passe : la commande prise par le serveur part sans référence unique (`mobile/lib/screens/table_service.dart:54`, `backend/src/Controller/Api/OrderController.php:55-66`). En plus, elle est d'abord enregistrée « en attente », puis validée (`ExpressOrders.php:213-215`) : si la validation échoue, une commande fantôme reste en attente.
- Exemple : réseau 3G lent en terrasse. Le serveur appuie sur « Envoyer », rien ne se passe pendant 45 s, il réappuie. Deux commandes, deux tickets en cuisine, deux sorties de stock, et une addition doublée.
- Correction : faire comme la caisse (`clientRef` + contrainte unique), et tout faire dans une seule transaction.

**C5. Le serveur voit le total des espèces avant de compter le tiroir**
- Ce qui se passe : `/api/till` renvoie le total du jour par moyen de paiement à tout le monde (`backend/src/Controller/Api/TillController.php:38-41`), et l'écran de caisse l'affiche (`mobile/lib/screens/till_screen.dart:562-566`). Pourtant, ailleurs, l'employé ne voit pas l'argent (`Cafe::showsMoneyTo`, `FinishDayController.php:78`).
- Exemple : le serveur lit « espèces 412,500 DT », compte 380 DT dans le tiroir, et ajoute une « sortie de caisse » de 32,500 DT pour un achat inventé (voir I1). La caisse paraît juste.
- Correction : n'envoyer ces totaux qu'à ceux qui voient l'argent ; pour l'employé, ne montrer que ses propres tickets.

### Importants (à corriger ce mois-ci)

**I1. Un employé peut noter des sorties d'argent sans contrôle**
- Ce qui se passe : au premier comptage, l'employé peut ajouter des « sorties de caisse ». Elles deviennent des dépenses payées en espèces et réduisent la caisse attendue (`ClosureController.php:371-386`). Il n'y a ni plafond, ni justificatif, ni validation par le gérant.
- Exemple : « Achat citrons 30 DT » sans ticket : le manque disparaît.
- Correction : une sortie notée par un employé reste « à vérifier » par le gérant ; demander une photo du ticket d'achat au-delà d'un montant.

**I2. Changement de moyen de paiement : la trace est incomplète**
- Ce qui se passe : seul le dernier changement est gardé (`backend/src/Entity/RegisterTicket.php:64-66`, `TableOrder::notePaymentChange` ligne 266). À table, un serveur change le paiement de n'importe quelle commande du jour (`ExpressOrders.php:412`). Le bouton « Servie · carte » passe par `serve()` sans dire qui l'a fait (`ExpressOrders.php:445`).
- Exemple : un ticket encaissé en espèces passe en « carte » : 20 DT sortent du tiroir attendu. Personne ne le voit tant qu'on ne rapproche pas avec le terminal de paiement.
- Correction : garder l'historique complet des changements ; limiter l'employé à ses propres commandes ; montrer au gérant, à la clôture, la liste des changements « espèces → carte » du jour.

**I3. Annulation sans motif, et sur des jours déjà clôturés**
- Ce qui se passe : le motif est facultatif (`TillController.php:143`, `OrderController.php:128`). Une annulation recalcule la vente de son jour (`RegisterSales.php:153-165`), même si ce jour est compté et clos depuis longtemps.
- Correction : motif obligatoire, choisi dans une liste courte (erreur de saisie, client parti, produit manquant, offert). Pour un jour passé, demander une confirmation et le noter dans le résumé du lendemain.

**I4. La caisse ralentit au fil de la journée et des semaines**
- Ce qui se passe : chaque ticket défait **toute** la sortie de stock du jour puis la refait (`RegisterSales.php:229-277`, `ClosureValidator.php:70-82`), en recréant un lot de stock par produit à chaque fois (`backend/src/Service/Stock/StockLedger.php:80-96`). Pendant ce temps, l'établissement est verrouillé, donc les autres ventes attendent. C'est pareil pour les tables (`ExpressOrders.php:341-398`).
- Exemple : à 22 h, avec 300 tickets et 20 ingrédients, chaque vente refait 300 tickets × 20 sorties. Les serveurs attendent devant l'écran, et la table des lots grossit chaque jour.
- Correction : à chaque ticket, n'ajouter que **ses** sorties de stock (et ne retirer que les siennes s'il est annulé). Garder le recalcul complet pour la correction du gérant.

**I5. Double ticket en caisse si le réseau est lent**
- Ce qui se passe : la référence du ticket est créée à chaque appui (`mobile/lib/screens/till_screen.dart:128`). Si le serveur ne répond pas en 45 s, la vente n'est pas mise en attente (`mobile/lib/core/api.dart:252-254`) et le panier reste plein. Un nouvel appui crée une nouvelle référence.
- Correction : créer la référence une fois par panier, et la garder jusqu'à ce que la vente soit confirmée.

**I6. Comptage des ventes : pas de carte, et un seul comptage d'argent par jour**
- Ce qui se passe : tout est compté en espèces (`ClosureController.php:168`). « Finir ma journée » ne propose de compter que la première vente du jour (`FinishDayController.php:61-64`).
- Correction : ajouter un champ « payé par carte / D17 » au comptage ; une étape « argent » par service.

**I7. Vente faite hors ligne, envoyée plus tard**
- Ce qui se passe : la journée de vente et les prix sont pris au moment de l'**envoi**, pas de la vente (`RegisterSales.php:133-149`). Une vente renvoyée après le comptage du tiroir change l'écart après coup.
- Correction : envoyer l'heure de la vente avec la référence, et l'utiliser pour la journée de vente (dans une limite de quelques heures).

**I8. Aucun mode de vente choisi = tout est ouvert**
- Ce qui se passe : sans mode choisi, comptage, caisse et tables sont ouverts en même temps (`Cafe.php:454-462`). Rien n'empêche de compter à la main ce qui est déjà passé par les tables : il n'y a qu'un avertissement (`count_screen.dart:621-626`). De même, une photo de ticket Z peut s'ajouter à la vente « Caisse » de Mhasbi : la vente du jour est alors comptée deux fois.
- Correction : rendre le choix du mode obligatoire ; en mode « Caisse », refuser (ou signaler très fort) une photo de ticket Z pour le même jour.

### À améliorer

- **A1.** Après chaque vente, l'écran de caisse recharge tout : la carte, tous les tickets et 200 clients (`till_screen.dart`, `await _load()`). Sur un réseau faible, cela fait plusieurs secondes perdues par client. Il suffit d'ajouter le ticket reçu à la liste.
- **A2.** Pourboires « au serveur » : celui qui compte la caisse prend tout le pot (`backend/src/Service/Hr/Tips.php:80-82`). Avec plusieurs serveurs, il faut partager entre les serveurs du service.
- **A3.** Une fin de service sans casse et sans écart peut être envoyée deux fois : le contrôle cherche un mouvement de stock (`StockController.php:162-171`) et n'en trouve pas.
- **A4.** L'employé voit la valeur en dinars des écarts et de la casse dans la fin de service. C'est à cacher si l'établissement ne montre pas l'argent aux employés.
- **A5.** Il y a deux séries de numéros de ticket (caisse et tables). Mieux vaut un préfixe (C-000012 / T-000012).
- **A6.** Addition partagée : permettre de payer une part et de garder le reste ouvert.
- **A7.** Le résumé du jour compte le crédit client comme de l'argent « qui reste » (`backend/src/Service/Summary/DayReport.php:113`). Il faut le montrer à part.
- **A8.** Si on annule tous les tickets du jour, la vente « Caisse » est supprimée, et le comptage du tiroir déjà fait disparaît avec elle (`RegisterSales.php:238-246`).
- **A9.** Obligation légale : le ticket dit bien « non fiscal ». Mais les cafés de 2e et 3e catégorie (depuis le 1er novembre 2025) et les autres sociétés (depuis le 1er juillet 2026) doivent avoir une caisse homologuée NACEF (voir `docs/homologation-caisse.md`). Il faut le dire clairement à l'utilisateur dans les réglages du mode « Caisse ».

---

## 4. Préconisations

### Tout de suite (avant de valider)

1. Utiliser partout la journée de vente (`businessDay`) au lieu de la date du calendrier : comptage, fin de service, liste des commandes, feuille de comptage, « Ma journée ». Mettre la fin de journée à 4 h par défaut et la demander à l'inscription (C1).
2. Ne compter dans la caisse attendue des tables que ce qui est payé. Ajouter la liste « tables pas réglées » et un bouton « Impayé » (C3).
3. En « Salle et caisse », un seul comptage du tiroir pour les espèces de la caisse et des tables (C2).
4. Ajouter une référence unique aux commandes prises par le serveur, comme pour la caisse, et une seule transaction (C4).
5. Cacher à l'employé les totaux du jour de l'écran de caisse (C5). Mettre en « à vérifier » les sorties de caisse notées par un employé (I1).

### Ce mois-ci

6. Rendre la caisse rapide : à chaque ticket, n'ajouter que ses sorties de stock (I4). Mesurer le temps d'une vente à 300 tickets avant et après.
7. Garder la même référence de vente tant que la vente n'est pas confirmée (I5). Envoyer l'heure réelle d'une vente faite sans réseau (I7).
8. Motif d'annulation obligatoire. Historique complet des changements de paiement. Liste « espèces → carte » du jour pour le gérant (I2, I3).
9. Comptage des ventes : champ carte / D17, et un comptage d'argent par service (I6).
10. Rendre le mode de vente obligatoire, et bloquer le double comptage photo Z + caisse Mhasbi (I8).

### Plus tard

11. Retirer un seul plat d'une commande validée, avec motif (geste du gérant ou du chef de rang).
12. Changer de table, réunir deux tables, payer une part de l'addition et laisser le reste ouvert.
13. Crédit client (« kredi ») aussi à table.
14. Rapprochement avec le terminal de carte : le total carte du jour à confirmer par le gérant.
15. Préparer la voie NACEF (ticket fiscal) ou l'envoi des ventes à une caisse homologuée.
16. Ajouter des tests pour : la nuit après minuit, le mode « Salle et caisse », une table non payée à la clôture, le double envoi d'une commande à table, deux services dans la même journée.

---

## 5. Contrôles à faire à la main en vrai service avant de valider

Faire ces essais dans un vrai café, avec deux téléphones (un gérant, un serveur), un soir chargé.

**Caisse**
1. Vendre 3 cafés en espèces avec 10 DT reçus : la monnaie affichée est-elle juste ?
2. Vendre en carte, en D17 et à crédit (nom du client). Les totaux du jour sont-ils justes pour chaque moyen ?
3. Côté serveur : le total des espèces du jour est-il visible sur l'écran de caisse ? (Aujourd'hui, oui : c'est à corriger.)
4. Couper le wifi et les données, vendre 2 tickets, remettre le réseau. Il doit y avoir 2 tickets, pas 4.
5. Mettre le téléphone sur un réseau très lent et appuyer deux fois sur « Encaisser ». Combien de tickets ?
6. Le gérant annule un ticket : le ticket reste barré, le stock revient, le total du jour baisse.
7. Le serveur passe un de ses tickets d'espèces en carte : le gérant le voit-il quelque part ?
8. À 22 h, avec beaucoup de tickets : combien de secondes entre l'appui sur « Encaisser » et le message « Ticket encaissé » ?

**Tables / QR code**
9. Scanner le QR avec le téléphone d'un client et commander : le serveur entend-il l'alerte en moins de 15 secondes ?
10. Ne pas valider pendant 15 minutes : la commande expire-t-elle, et le client le voit-il ?
11. Le serveur prend une commande sur un réseau lent et réappuie : combien de commandes ?
12. Une table est servie mais n'a pas payé à la fermeture : quelle caisse attendue Mhasbi affiche-t-il ?
13. Addition partagée à 3, dont un en carte : les parts doivent faire le total, et la vente du jour doit montrer la bonne part en carte.
14. Appuyer sur « Servie · espèces », puis ouvrir l'addition de la table : la commande y est-elle encore ?

**Salle et caisse**
15. Encaisser 50 DT en espèces à la caisse et 30 DT en espèces à une table, puis compter 80 DT : Mhasbi dit-il « caisse juste » ?

**Comptage des ventes**
16. Compter le service du soir **après minuit** : sur quel jour est-il enregistré ? « Finir ma journée » est-il coché ?
17. Compter « Matin », puis « Soir » : peut-on compter l'argent des deux services ?
18. Un client a payé par carte : comment l'indiquer ?

**Fin de journée**
19. Faire « Finir ma journée » de bout en bout comme un serveur. Compter les appuis, et vérifier qu'aucun montant de la journée n'est visible.
20. Faire la fin de service avec 2 verres cassés : la casse est-elle en perte, et le stock de verres est-il juste ?
21. Envoyer deux fois la même fin de service : la seconde doit être refusée.
22. Noter un pourboire de 20 DT au comptage avec 3 serveurs au planning : qui reçoit quoi ?
23. Valider un objectif du jour (par exemple 30 citronnades) : la progression avance-t-elle à chaque vente, pour l'équipe et pour chaque serveur ?
24. Laisser la fin de journée à minuit et vendre à 23 h 55 puis à 0 h 05 : sur quels jours tombent les deux tickets ?

Si les contrôles 3, 5, 11, 12, 15 et 16 donnent le bon résultat après les corrections « tout de suite », la partie Service peut être validée.
