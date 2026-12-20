# Cahier des charges – Mhasbi, gestion de stock, comptabilité et trésorerie pour commerces

Version du 19 décembre 2026

Première cible : les cafés. Depuis cette version, l'application s'adresse aussi aux restaurants, boulangeries, épiceries et boutiques : le type d'activité est choisi à l'inscription et adapte le catalogue de départ.

## Contexte et objectifs

L'application tient le stock d'un café à jour sans saisie manuelle : les entrées viennent du scan des factures fournisseurs, les sorties du scan du bordereau de caisse à la clôture.

Aujourd'hui, les cafés suivent mal leur stock pour trois raisons :

- la saisie manuelle prend du temps et n'est pas faite régulièrement ;
- les factures fournisseurs ont des formats variés, certaines sont manuscrites ;
- beaucoup de caisses sont anciennes et n'exportent aucune donnée : seul le bordereau papier de clôture existe.

Objectifs du produit :

1. Connaître le stock réel de chaque produit à tout moment.
2. Réduire la saisie à une photo par facture et une série de photos par clôture.
3. Fournir des statistiques de ventes et de consommation à chaque clôture.
4. Être vendu en abonnement à plusieurs cafés.

## Utilisateurs et rôles

Chaque établissement a un propriétaire, qui peut ouvrir des accès à un gérant et à des employés, avec des droits différents (voir « Comptes multiples et contrôle à distance ») ; l'administrateur gère la plateforme.

| Rôle | Qui | Ce qu'il fait |
| --- | --- | --- |
| Gérant | Propriétaire ou responsable du café, seul utilisateur du compte | Paramètre les produits, les recettes, les prix et les seuils ; scanne les factures et les bordereaux ; valide les lectures ; consulte les statistiques ; gère le menu QR code et l'abonnement |
| Administrateur | L'éditeur de l'application | Gère les cafés clients, les abonnements, la facturation et le support |

Le gérant fait lui-même les scans des factures et des bordereaux. Chaque compte a son propre stock et ses propres statistiques.

## Entrées de stock : scan des factures

Chaque facture fournisseur est photographiée, lue automatiquement, vérifiée par l'utilisateur, puis ajoutée au stock.

Un café travaille avec une dizaine de fournisseurs. Leurs factures ont des formats différents ; certaines sont imprimées, d'autres manuscrites.

### Parcours

1. L'utilisateur photographie la facture avec son téléphone (une ou plusieurs pages).
2. L'application lit le fournisseur, la date, le numéro de facture et chaque ligne : désignation, quantité, unité, prix unitaire, total, puis les totaux HT, TVA et TTC de la facture.
3. Un écran de vérification affiche l'image à côté des lignes lues. Les champs dont la lecture est incertaine sont surlignés.
4. L'utilisateur corrige si besoin, puis valide.
5. Le stock de chaque produit concerné augmente ; la facture et son image sont archivées.

### Correspondance des produits

L'application apprend à relier une désignation fournisseur à un produit du café. Exemple : « Café grain Lavazza 1 kg » correspond au produit « Café en grain », avec une conversion de 1 unité = 1 000 g.

- À la première apparition d'une désignation, l'utilisateur choisit le produit et la conversion.
- Aux factures suivantes du même fournisseur, la correspondance est proposée automatiquement.
- L'utilisateur peut modifier une correspondance à tout moment.

### Règles

- Aucune facture n'entre dans le stock sans validation humaine.
- Une facture déjà enregistrée (même fournisseur, même numéro) est signalée comme doublon.
- Les prix d'achat sont conservés pour calculer le coût des produits vendus.

## Sorties de stock : bordereau de caisse et recettes

À chaque clôture, le bordereau de caisse est scanné ; les ventes lues sont converties en ingrédients consommés grâce aux fiches recettes.

La caisse est ancienne et n'exporte rien : le bordereau papier est la seule source des ventes. Il remplacera la feuille de ventes tenue à la main aujourd'hui.

### Parcours de clôture

1. L'utilisateur photographie le bordereau, page par page ; le nombre de pages n'est pas limité.
2. L'application assemble les pages et lit la date, le total encaissé, sa répartition par mode de paiement si elle figure, et la liste des articles vendus avec leur quantité.
3. Un écran de vérification affiche les lignes lues à côté des images ; l'utilisateur corrige et valide.
4. Chaque article vendu est multiplié par sa recette, et les quantités d'ingrédients sont retirées du stock.
5. Les statistiques de la journée sont mises à jour.

### Fiches recettes

Chaque article de la caisse a une fiche qui liste ses ingrédients et leurs quantités. Ces recettes types sont préremplies à la création du compte, et chaque gérant les ajuste à ses tasses et à ses dosages :

| Article vendu | Ingrédients | Quantité par vente |
| --- | --- | --- |
| Expresso | Café en grain | 14 g |
| Noisette | Café en grain + lait | 14 g + 20 ml |
| Cappuccino | Café en grain + lait | 14 g + 120 ml |
| Café latte | Café en grain + lait | 14 g + 200 ml |
| Chocolat chaud | Chocolat en poudre + lait | 25 g + 200 ml |
| Thé | Sachet de thé | 1 sachet |
| Sirop | Sirop | 1 dose = 20 ml |
| Canette de soda | Canette de soda | 1 unité |

- Un produit revendu tel quel (canette, bouteille) a une recette d'un seul ingrédient, à 1 unité.
- Un article du bordereau sans recette est signalé pour que le gérant la crée.
- Comme pour les factures, l'application apprend à relier le libellé du bordereau à la bonne fiche recette.
- Aucun alcool n'est vendu. Les sirops sont vendus à la dose : la bouteille entre en stock en millilitres (une bouteille de 70 cl = 700 ml), chaque dose vendue en retire 20 ml, et le stock affiche les bouteilles pleines et le reste de la bouteille entamée.

### Règles

- Un grand café peut avoir plusieurs caisses : le gérant scanne un bordereau par caisse, et l'application les additionne pour la journée. Un second bordereau pour la même caisse et le même jour est signalé.
- Le total encaissé lu sur le bordereau est contrôlé contre la somme des lignes.

## Qualité de la lecture

Chaque correction manuelle fait perdre du temps au gérant et réduit l'intérêt de l'application : le scan doit donc livrer des informations claires, et la plupart des documents doivent se valider sans aucune correction.

### À la prise de vue

- Guidage en direct : cadre qui détecte les bords du document, message si la photo est floue, trop sombre ou coupée.
- Déclenchement automatique dès que l'image est nette et bien cadrée.
- Redressement de la perspective et amélioration du contraste avant l'envoi.
- Pages d'un même document regroupées automatiquement, dans le bon ordre.

### À la lecture

- Reconnaissance du fournisseur (en-tête, logo, matricule fiscal) pour appliquer directement ses correspondances produits connues.
- Contrôles de cohérence automatiques : quantité × prix unitaire = total de la ligne, somme des lignes = total de la facture, total du bordereau = somme des ventes.
- Pré-remplissage à partir de l'historique : désignations déjà vues, prix proches du dernier prix payé, quantités habituelles.
- Un indice de confiance par champ : seuls les champs incertains ou incohérents sont signalés, les autres sont pré-validés.

### À la vérification

- L'écran montre d'abord uniquement ce qui demande une action ; les lignes sûres sont repliées.
- Correction en un appui : liste des produits les plus probables, clavier numérique pour les quantités et les prix.
- Validation du document entier en un geste quand tout est cohérent.

### Apprentissage

- Chaque correction du gérant est enregistrée et réutilisée pour le même fournisseur ou le même libellé de caisse.
- Deux indicateurs suivis par fournisseur : la part des documents validés sans correction et le temps moyen de vérification. Les objectifs chiffrés seront fixés après le test avec un café pilote.

## Stock, alertes et statistiques

Le stock théorique se met à jour à chaque facture et à chaque clôture ; le gérant le compare au stock réel lors d'un inventaire.

### Stock

- Liste des produits avec la quantité en stock, l'unité et la valeur selon la méthode de valorisation choisie.
- Historique des mouvements par produit : entrées (factures), sorties (clôtures), ajustements (inventaires, pertes).
- Saisie d'une perte ou d'une casse, avec un motif.

### Méthode de valorisation

Chaque café choisit dans ses paramètres comment ses sorties de stock sont valorisées ; ce choix fixe le coût des produits vendus, la marge et la valeur du stock.

| Méthode | Principe | Usage |
| --- | --- | --- |
| PEPS (premier entré, premier sorti) | Chaque sortie est valorisée au prix des lots les plus anciens encore en stock | Méthode par défaut ; admise par le Plan comptable général |
| CMUP (coût moyen unitaire pondéré) | Chaque sortie est valorisée au prix moyen du stock, recalculé à chaque facture | Admise par le Plan comptable général ; la plus simple à lire |
| DEPS (dernier entré, premier sorti) | Chaque sortie est valorisée au prix des lots les plus récents | Analyse de gestion uniquement : interdite en France pour les comptes annuels |

- Le choix de DEPS affiche un avertissement : les chiffres ne doivent pas servir à la comptabilité officielle.
- La méthode s'applique à tous les produits du café. Un changement prend effet au début d'une période et reste tracé, car la comptabilité impose de ne pas changer de méthode sans justification.
- Pour PEPS et DEPS, l'application garde chaque lot d'achat (date, quantité, prix) issu des factures.

Sources : [Clementine, évaluation des stocks](https://www.clementine.fr/blog/comptabilite-social-et-juridique/evaluation-des-stocks/) · [Hayot Expertise, inventaire et méthodes](https://hayot-expertise.fr/blog/inventaire-physique-stocks-comptage-cloture)

### Alertes

- Le gérant fixe un seuil minimum par produit.
- Quand le stock passe sous ce seuil, l'application envoie une notification.
- Une alerte signale aussi une facture ou une clôture en attente de validation.

### Inventaire

- Le gérant saisit les quantités comptées.
- L'application affiche l'écart entre stock théorique et stock réel, par produit et en dinars.
- Un écart récurrent signale une recette mal dosée, du gaspillage ou des pertes non déclarées.

### Tableau de bord

Ces indicateurs sont recalculés à chaque clôture :

| Indicateur | Détail |
| --- | --- |
| Chiffre d'affaires | Par jour, semaine, mois ; comparaison avec la période précédente |
| Ventes par article | Quantités vendues, classement des meilleures ventes |
| Consommation par ingrédient | Exemple : kilos de café consommés par semaine |
| Coût et marge | Coût des ingrédients par article vendu, marge brute |
| Achats par fournisseur | Montants et évolution des prix d'achat |
| Écarts d'inventaire | Montant des écarts par période |

## Menu en ligne par QR code

Le gérant génère un QR code à poser sur les tables ; en le scannant, les clients voient le menu du café avec les produits et les prix déjà enregistrés dans l'application.

### Côté gérant

- Génération du QR code depuis son espace, téléchargeable en image ou en PDF pour l'imprimer (chevalet de table, vitrine, comptoir).
- Chaque article de la caisse a un prix de vente, saisi par le gérant dans sa fiche ; le menu s'en sert directement.
- Le gérant classe les articles par catégorie (boissons chaudes, boissons fraîches, snacks…) et choisit ceux qui apparaissent.
- Un prix ou un article modifié apparaît aussitôt sur le menu, sans réimprimer le QR code.
- Le gérant modifie son menu à tout moment depuis l'application mobile ou le tableau de bord : nom et description des articles, prix, catégories, ordre d'affichage, articles visibles ou masqués. Le QR code reste le même ; seul le contenu du menu change.

### Côté client

- Le QR code ouvre une page web publique : aucune application à installer, aucun compte à créer.
- La page affiche le nom du café, les catégories, les articles et leurs prix.
- La page s'adapte au téléphone et s'affiche vite, même avec une connexion faible.
- Le menu complète l'affichage des prix en salle, sans le remplacer ; ses prix viennent directement de la base et sont donc toujours à jour.

### Lien avec le stock

- En option, un article est masqué automatiquement quand un de ses ingrédients est en rupture.

## Commande express à table

Le client s'installe, scanne le QR code de sa table et passe sa commande depuis son téléphone. La commande s'affiche aussitôt chez le gérant avec le numéro de la table. Le gérant la valide : le ticket de caisse sort, la vente est enregistrée et le stock baisse automatiquement par les recettes.

### Tables et QR codes

- Le gérant indique dans les Réglages le nombre de tables de l'établissement (par exemple 12).
- L'application génère un QR code par table (« Table 1 », « Table 2 »…), sur une page prête à imprimer : un QR par chevalet, avec le nom du café et le numéro de la table.
- Chaque QR code contient un jeton non devinable propre à la table : un client ne peut pas commander pour une autre table en changeant un numéro dans l'adresse.
- Ajouter des tables ne change pas les QR codes déjà imprimés. Un QR code perdu ou copié peut être régénéré, ce qui désactive l'ancien.

### Plan de salle

- Le gérant dessine le plan de sa salle à l'identique : il place chaque table sur une grille à l'endroit où elle se trouve vraiment (salle, terrasse, étage), et peut la nommer (« Terrasse 3 »).
- L'écran Commandes affiche ce plan : une table qui a une commande en attente s'allume, avec le nombre de commandes ; un appui ouvre ses commandes.
- Sans plan dessiné, les tables s'affichent en liste par numéro.

### Côté client

- Le QR code ouvre la carte de l'établissement, sans application ni compte, avec un bouton « Ajouter » sur chaque article visible.
- Chaque article montre sa photo quand le gérant en a mis une dans « Carte et prix ». La photo est réduite pour le téléphone (480 px), elle s'affiche donc vite. Les catégories restent en haut de l'écran pendant que le client fait défiler la carte.
- En touchant un article, le client ouvre sa fiche : grande photo, description, prix et quantité.
- Le client compose son panier. Un bouton « Voir mon panier », en bas de l'écran, affiche le nombre d'articles et le total. Le panier reprend chaque ligne : il peut y changer les quantités, retirer un article ou vider le panier. Il ajoute une remarque facultative (« sans sucre »), voit le total, puis envoie la commande.
- Une page de suivi lui montre l'état de sa commande : envoyée, acceptée, servie, ou refusée (article épuisé…).
- Le paiement se fait au serveur ou à la caisse, comme d'habitude : pas de paiement en ligne.
- Protection contre les abus : nombre de commandes limité par table et par adresse IP, quantités plafonnées, commande refusée si la fonctionnalité est fermée ou l'établissement fermé.
- Commande sur place uniquement : le gérant enregistre l'emplacement du café (Réglages > Tables et QR codes > Emplacement du café), depuis le café, dans une fenêtre « Autoriser / Refuser » : « Autoriser » prend la position et l'enregistre automatiquement, « Refuser » laisse la commande ouverte de partout (et retire un emplacement déjà enregistré). Le téléphone du client donne alors sa position à l'envoi. La commande est refusée s'il est à plus de 50 mètres, ou s'il refuse la localisation : le client est invité à appeler le serveur. La position sert seulement à cette vérification, elle n'est pas gardée. Sans emplacement enregistré, on peut commander de partout.
- Durée limitée : le client a 15 minutes après le scan du QR code pour envoyer sa commande. Passé ce délai, il recharge la carte (son panier est gardé) ou rescanne le QR code. Un lien copié et envoyé hors du café ne sert donc pas longtemps.

### Côté gérant et employés

- Nouvel écran « Commandes » pour le propriétaire, le gérant et les employés choisis : commandes en attente en haut, avec la table, l'heure, les articles, la remarque et le total.
- Alerte sonore, vibration et message à l'arrivée d'une commande, sur n'importe quel écran de l'application (pas seulement « Commandes ») ; le nombre de commandes à valider s'affiche en badge dans le menu et sur l'onglet « Commandes » du téléphone, et dans « À faire maintenant » sur l'accueil.
- Le gérant (ou l'employé autorisé) valide la commande, ou la refuse avec un motif que le client voit. Il peut corriger une quantité avant de valider (article épuisé).
- Le bouton « Valider et imprimer le ticket » valide et ouvre aussitôt l'impression du ticket (ordinateur) ou son partage (téléphone).
- Une fois servie, la commande est marquée « Servie · espèces » ou « Servie · carte ». Le moyen de paiement peut être corrigé ensuite.
- Une quantité baissée à la validation (article épuisé) est notée sur la commande et le client la voit sur sa page de suivi. Le suivi reste sur le téléphone du client pendant 2 heures, même s'il ferme la page.
- Une commande qui n'est pas validée dans les 15 minutes expire d'elle-même : elle passe en « Expirée », ne peut plus être validée et rien n'est vendu ni sorti du stock. Le client le voit sur sa page de suivi, avec l'invitation à appeler le serveur.

### Validation : ticket, ventes et stock

- À la validation, Mhasbi édite le ticket de caisse de la commande : nom et matricule fiscal de l'établissement, numéro de table, date et heure, numéro de ticket qui se suit sans trou, articles, quantités, prix TTC, TVA par taux et total.
- Les commandes validées d'une journée forment une seule vente du jour (caisse « Commandes à table »), tenue à jour à chaque validation, annulation ou changement de moyen de paiement, avec le total en espèces et par carte. Chiffre d'affaires, ventes par article et marges en tiennent compte. Cette vente ne se modifie pas à la main : on annule la commande concernée.
- Les commandes à table ne comptent pas comme « caisse fermée » : le rappel de fermer la caisse reste affiché tant que la vraie caisse du jour n'est pas fermée. L'écran « Compter les ventes » affiche ce qui est déjà compté par les commandes à table, pour ne pas le compter deux fois.
- Le stock baisse aussitôt par les recettes, comme pour le comptage des ventes. Un produit qui passe sous zéro est signalé au gérant.
- Une commande validée par erreur peut être annulée par le gérant : un ticket d'annulation est émis et la sortie de stock est défaite. Un ticket émis n'est jamais effacé.
- Les commandes express qui sont aussi saisies sur une autre caisse seraient comptées deux fois : l'établissement choisit l'une ou l'autre pour ces ventes.

### Ticket fiscalisé selon la norme tunisienne

L'arrêté du ministre des Finances du 14 octobre 2025 (JORT n° 125) rend la caisse enregistreuse obligatoire pour la consommation sur place. Il s'applique depuis le 1er novembre 2025 aux restaurants touristiques, aux cafés de 2e et 3e catégories et aux salons de thé. Il s'étend aux autres personnes morales depuis le 1er juillet 2026, puis aux personnes physiques le 1er juillet 2027 (régime réel) et le 1er juillet 2028 (les autres). La caisse doit être homologuée par le ministère des Finances, qui a ouvert une plateforme d'homologation pour les fournisseurs.

Un ticket ne devient donc « fiscalisé » qu'en sortant d'un système homologué. Deux voies sont possibles :

| Voie | Principe | Conséquence |
| --- | --- | --- |
| A. Brancher une caisse homologuée | Mhasbi envoie la commande validée à la caisse homologuée de l'établissement, qui émet le ticket fiscal | Plus rapide ; dépend de l'interface (API) proposée par le fournisseur de caisse |
| B. Faire homologuer Mhasbi | Mhasbi devient lui-même le logiciel de caisse homologué (module fiscal, journal inaltérable, transmission à l'administration) | Plus long et plus coûteux ; fait de Mhasbi une caisse complète |

En attendant, le ticket édité par Mhasbi porte la mention « Ticket non fiscal – bon de commande » et ne remplace pas le ticket de la caisse homologuée.

Décision du 19 décembre 2026 : la commande express démarre avec le ticket non fiscal. La voie B (faire homologuer Mhasbi) sera étudiée ensuite : exigences de la plateforme d'homologation, module fiscal, journal inaltérable, transmission à l'administration, coût et délais.

### Règles

- Fonctionnalité ouverte ou fermée par l'éditeur, comme les autres (back-office, formules).
- Prix toujours repris de la carte au moment de la commande : le client ne peut pas envoyer son propre prix.
- Commande gardée avec son historique (envoyée, validée, refusée, servie, annulée, par qui et quand).

## Comptabilité, trésorerie et reporting

L'application transforme les factures et les clôtures déjà scannées en comptabilité simplifiée, en suivi de trésorerie et en états de gestion : le gérant pilote son café sans ressaisie, et son comptable reçoit des exports prêts à l'emploi.

L'application prépare les chiffres ; elle ne remplace ni le comptable ni un logiciel de comptabilité officiel.

### Comptabilité

- Journal des achats : chaque facture validée devient une écriture avec le fournisseur, la date et les montants HT, TVA et TTC.
- Journal des ventes : chaque clôture donne le chiffre d'affaires du jour, la TVA collectée et, si le bordereau l'indique, la répartition entre espèces et carte.
- Frais généraux : loyer, salaires, électricité, eau, internet, remboursements de crédit. Le gérant les saisit une fois comme charges récurrentes, ou scanne la facture et la classe en « frais généraux » au lieu de « marchandises ».
- Catégories de charges simples, chacune reliée à un compte comptable que le comptable peut ajuster.
- Suivi des factures fournisseurs : payée ou à payer, date d'échéance, mode de paiement, alerte avant l'échéance.
- Une facture sans date d'échéance est attendue 30 jours après sa date : elle n'apparaît pas « en retard » le jour même.
- TVA du mois : TVA collectée sur les ventes moins TVA déductible sur les achats, pour préparer la déclaration des cafés soumis à la TVA.
- Export mensuel pour le comptable : journaux des achats, des ventes et des charges en Excel ou CSV, avec les images des factures.

### Trésorerie

- Soldes de caisse et de banque : le gérant saisit les soldes de départ, puis l'application ajoute les encaissements des clôtures et retire les factures et charges payées.
- Contrôle de caisse : à chaque clôture, le gérant saisit les espèces comptées et l'application affiche l'écart avec les espèces attendues.
- Échéancier : factures fournisseurs et charges à payer dans les prochains jours.
- Prévision de trésorerie à 30, 60 et 90 jours : ventes prévues d'après l'historique de chaque jour de la semaine, moins les paiements prévus. Alerte si le solde prévu devient négatif.

### États de gestion

| État | Ce qu'il montre | Fréquence |
| --- | --- | --- |
| Résumé du jour | Chiffre d'affaires, articles les plus vendus, écart de caisse, alertes de stock | Chaque clôture |
| Compte de résultat simplifié | Chiffre d'affaires − coût des marchandises vendues = marge brute ; marge brute − frais généraux = résultat | Mensuel |
| Coût matière | Part du chiffre d'affaires dépensée en ingrédients, au global et par article | Hebdomadaire et mensuel |
| Rentabilité du menu | Marge de chaque article ; articles à la fois populaires et rentables, et articles à revoir | Mensuel |
| Seuil de rentabilité du café | Chiffre d'affaires minimum par mois et par jour pour couvrir les frais généraux | Mensuel |
| Trésorerie | Soldes de caisse et de banque, échéancier, prévision | Quotidien |
| TVA | TVA collectée, TVA déductible, TVA à payer | Mensuel |
| Achats | Montants par fournisseur, évolution des prix, alerte quand un prix augmente | Mensuel |
| Stock | Valeur du stock, produits qui ne tournent pas, pertes et écarts d'inventaire | Mensuel |
| Comparaisons | Mois par rapport au mois précédent et au même mois de l'année précédente ; ventes par jour de la semaine | Mensuel |

- Chaque état s'exporte en PDF et en Excel.
- Un résumé de la semaine est envoyé par e-mail au gérant chaque lundi.
- Ces états complètent le tableau de bord décrit plus haut.

## Fonctionnalités complémentaires

Fonctionnalités identifiées en se mettant à la place d'un gérant. Elles s'ajoutent à la première version, dans l'ordre de la feuille de route à la fin de cette section.

### Équipe et planning (réalisé)

- Liste de l'équipe : nom, poste (serveur, barman, caissier, cuisinier…), téléphone, heures prévues au contrat par semaine.
- Une personne qui part est retirée de l'équipe sans effacer ses anciens plannings.
- Planning de la semaine, du lundi au dimanche : services par jour avec heure de début et de fin. Un service peut finir après minuit (18:00 → 02:00).
- Horaires types en un geste : matin, après-midi, journée, soirée.
- Une personne ne peut pas avoir deux services qui se chevauchent, même d'un jour sur l'autre.
- Heures prévues par personne et pour l'équipe ; alerte quand une personne dépasse les heures de son contrat.
- Recopie de la semaine précédente, avec confirmation si la semaine contient déjà des services.
- Partage du planning en texte, prêt à envoyer sur le groupe WhatsApp de l'équipe.
- Plus tard : pointage des heures réellement faites, demandes de congé et d'échange de service par les employés, rappel la veille du service.

### Comptes multiples et contrôle à distance (réalisé)

- Plusieurs accès par établissement, avec des droits différents :

| Rôle | Ce qu'il peut faire |
| --- | --- |
| Propriétaire | Tout : comptes des autres, rôles, réglages de l'établissement (méthode de valorisation), abonnement |
| Gérant | Tout le travail quotidien : documents, stock, dépenses, planning, résumé du jour. Active ou désactive les comptes des employés. Voit l'argent du mois (bilan, banque et caisse, export comptable) seulement si le propriétaire le veut (Réglages > Équipe et accès) ; il ne voit jamais les salaires |
| Employé | Commandes des tables, comptage des ventes (si ouvert), fin de service (si le propriétaire l'ouvre : il compte ce qui reste et la casse, sans voir le stock ni le restant attendu), photo des tickets Z, son planning et son compte (« Moi ») |

- Le créateur de l'établissement en est le propriétaire. Il ajoute un compte par son adresse e-mail et reçoit un mot de passe provisoire, affiché une seule fois, à transmettre à la personne. Celle-ci le change dans « Mon compte ».
- Un compte employé peut être relié à une personne du planning : l'employé voit alors ses services de la semaine.
- Retirer l'accès déconnecte la personne aussitôt ; son historique est conservé. Le propriétaire peut aussi générer un nouveau mot de passe provisoire en cas d'oubli. Si c'est le propriétaire qui a oublié le sien, Mhasbi lui en crée un depuis le back-office (« Aide client »), à lui dicter au téléphone.
- Sur l'application, l'employé n'a que quelques onglets : Commandes, Compter, Fin de service, Photo, Moi (son planning et son compte). Après l'envoi d'un ticket Z, l'application lui demande les espèces comptées dans le tiroir. Il ne peut pas recompter une caisse déjà comptée : seul un gérant corrige.
- Chaque comptage de caisse garde le nom de la personne qui l'a fait.
- Résumé de la journée, consultable jour par jour dans l'application et partageable sur WhatsApp, SMS ou par copier-coller :
  - ventes de la journée et, par caisse, l'écart de caisse et qui a compté ;
  - pertes déclarées, avec la quantité, le produit et le motif ;
  - factures reçues dans la journée, avec leurs fournisseurs ;
  - documents en attente de vérification ;
  - équipe prévue le lendemain.
- Le même résumé part chaque soir par e-mail au propriétaire et aux gérants qui l'ont demandé (« Mon compte »), par une tâche planifiée sur le serveur (`app:summary:send`, par exemple à 23 h 30). L'envoi automatique sur WhatsApp demandera l'API WhatsApp Business : plus tard.
- Plus tard : écarts de caisse cumulés par personne et par service (matin, soir), avec les écarts répétés mis en évidence ; plusieurs établissements dans un même compte, avec passage de l'un à l'autre et un tableau de bord global.

### Crédit clients (carnet) — plus tard

- Fiche par client : nom, téléphone, plafond de crédit facultatif.
- Achats à crédit et remboursements, avec la date et le montant.
- Total dû par client et pour tout le commerce, clients qui n'ont rien remboursé depuis longtemps.
- Rappel de paiement envoyé par WhatsApp ou SMS, avec le relevé.
- Le crédit accordé et les remboursements entrent dans la trésorerie.

### Chèques et traites — plus tard

- Chèques émis aux fournisseurs : numéro, banque, montant, date d'encaissement prévue, facture réglée.
- Chèques et traites reçus des clients, avec leur date de remise à la banque.
- Alerte avant l'encaissement d'un chèque émis si le solde bancaire prévu est insuffisant.
- Les dates d'encaissement alimentent la prévision de trésorerie.

### Caisse au quotidien

- Fond de caisse saisi à l'ouverture.
- Sorties d'espèces pendant la journée (pain, glace, petite réparation, livreur) saisies en quelques secondes, avec photo du ticket facultative.
- Ces sorties sont déduites des espèces attendues : l'écart de caisse devient juste.

### Achats et fournisseurs

- Bon de commande proposé à partir du stock bas et de la consommation moyenne, modifiable, envoyé au fournisseur par WhatsApp.
- À la réception de la facture : comparaison commande / livraison / facture, écarts signalés.
- Alerte quand un fournisseur augmente un prix, comparaison des prix entre fournisseurs pour un même produit.
- Consignes (bouteilles, caisses, gaz, fûts) : ce qui est à rendre et ce qui est dû.
- Avoirs et retours de marchandise abîmée.

### Marges et prix de vente

- Coût de revient de chaque article à partir de sa recette et des derniers prix d'achat.
- Marge par article ; alerte quand une marge baisse sous un seuil après une hausse de prix.
- Prix de vente conseillé pour retrouver la marge visée.

### Péremption et invendus

- Date de péremption saisie à la réception (épicerie, boulangerie), alerte quelques jours avant.
- Suivi des invendus et du gaspillage, par jour et par produit.

### Personnel et paie (réalisé)

- Salaire mensuel convenu sur la fiche de chaque salarié (écran « Mon équipe »).
- Paie du mois (Gestion › Paie) : le salaire convenu est proposé et doit être confirmé chaque mois par le gérant. Il peut l'ajuster (heures en plus, absence, prime) avec un motif.
- Avances sur salaire : montant, date, mode de paiement (espèces, virement, carte, chèque). Une avance ne peut pas dépasser le reste à payer du mois.
- Solde de fin de mois : le reste à payer est proposé ; il est versé en une fois.
- Reste à payer par personne et pour l'équipe ; salaires à confirmer signalés.
- Chaque avance et chaque solde deviennent une charge payée (catégorie Salaires) : ils sortent de la caisse ou de la banque à leur date. Un versement saisi par erreur s'annule depuis la paie, ce qui supprime aussi la charge.
- Le bilan du mois compte le salaire prévu de chaque salarié, même s'il n'est pas encore versé : les avances et soldes du mois ne s'y ajoutent pas (pas de double compte). Le bilan affiche la part pas encore versée.
- Historique des 12 derniers mois pour chaque salarié : salaire, avances, versé, reste dû.
- Heures prévues au planning du mois affichées à côté du salaire.
- Plus tard : charges sociales (CNSS), bulletin de paie imprimable, heures pointées.

### Planning généré par règles de gestion (réalisé)

Le gérant renseigne une fois les règles et la situation de chaque salarié ; l'application prépare le planning du mois, qu'il ajuste ensuite à la main.

- Situation de chaque salarié (fiche « Mon équipe ») :
  - nombre d'enfants à charge : moins de soirées et de dimanches ;
  - habite loin : pas d'ouverture avant 7 h ni de fermeture après 22 h ;
  - préférence : matin, après-midi, soir ou indifférent ; jours de repos souhaités ;
  - heures par semaine au contrat.
- Règles de l'établissement (Planning › Règles du planning) :
  - services types avec horaires et moment de la journée (par défaut : matin 7 h–15 h, soir 15 h–23 h) ;
  - nombre de personnes nécessaires par service et par jour (renfort le week-end, soir de match…) ;
  - repos minimum entre deux services (11 h par défaut), heures maximales par semaine (48 h), jours de repos par semaine (1).
- Génération d'un mois entier (Planning › Générer le mois) :
  - règles obligatoires d'abord : un service par jour et par personne, repos minimum, heures maximales, jours de repos ; seules les personnes de l'équipe active sont planifiées ;
  - puis, au mieux : préférences, jours de repos souhaités, éloignement, enfants, heures du contrat, répartition équitable des soirées et des week-ends ;
  - les jours les plus chargés de chaque semaine sont pourvus d'abord, puis un échange entre deux personnes est tenté quand une place reste vide ou qu'une préférence peut être mieux respectée ;
  - les services de la semaine précédente et de la suivante sont pris en compte pour le repos et les heures.
- Aperçu avant enregistrement : services prévus, places non pourvues, répartition par personne (heures, soirs, week-ends) et ce qui n'a pas pu être respecté (« Sami Ben Ali : travaille 6 fois en dehors de sa préférence (le matin), faute de remplaçant »).
- Mois en cours : le planning est préparé à partir d'aujourd'hui, les jours passés ne changent pas ; un mois passé ne peut pas être généré. Si des services existent déjà, l'application demande confirmation avant de les remplacer.
- Le planning généré reste modifiable service par service, puis se partage comme avant.
- Plus tard : congés et absences déclarés à l'avance, compétences par poste (barman, caisse), horaires de Ramadan.

![Aperçu du planning généré pour le mois](planning-genere.png)

### Obligations fiscales tunisiennes

- Préparation de la déclaration de TVA mensuelle à partir des factures et des ventes.
- Retenue à la source sur les factures fournisseurs concernées, avec l'attestation.
- Envoi du dossier mensuel au comptable par e-mail, directement depuis l'application.
- Veille sur l'extension de la facture électronique (El Fatoora / TTN) aux petits commerces.

### Version ordinateur (réalisé)

La même application Flutter s'ouvre dans le navigateur. Au-delà de 900 points de large, la mise en page s'adapte au travail de bureau :

- Menu latéral toujours affiché, en mots simples, rangé comme la journée d'un café : Accueil, Commandes des tables (avec le nombre en attente), Ma journée, puis Caisse et ventes (Compter les ventes, Fin de service, Fermer la caisse, Sorties d'argent), Stock (Stock et pertes, Commander aux fournisseurs, Recevoir une livraison, Fournisseurs), Carte et salle (Articles et prix, Tables et QR codes), Argent (Bilan du mois, Banque et caisse, Factures et documents) et Équipe (Planning, Pointage, Salaires). Plusieurs domaines peuvent rester ouverts. Ce qu'un compte ne peut pas faire n'apparaît pas.
- Sur téléphone, cinq onglets : Accueil, Commandes (avec le nombre en attente), Scanner, Stock, Plus. « Plus » reprend tout le menu, avec une ligne d'explication sous chaque entrée.
- L'accueil commence par « À faire maintenant » : commandes à valider, documents à vérifier, caisse du jour à fermer, paiements en retard.
- Réglages allégés : établissement, équipe et accès, tables, langue ; les réglages rares (calcul de la valeur du stock, remise à zéro) sont repliés dans « Avancé », sans sigles comptables.
- Tableau de bord en deux colonnes : l'activité à gauche, les échéances, les meilleures ventes et le stock bas à droite.
- Planning en tableau : une ligne par personne, une colonne par jour ; un clic sur une case vide ajoute un service pour cette personne, un clic sur un service le modifie.
- Factures, clôtures et charges en tableaux triables (date, fournisseur, montant, état, paiement).
- Vérification d'un document : la photo en grand à gauche, zoomable, les champs à droite, pour comparer sans changer d'écran.
- Envoi de documents par glisser-déposer ou sélection de plusieurs fichiers, photos ou PDF (factures reçues par e-mail). Sur téléphone, un bouton « Fichier » permet aussi d'envoyer un PDF.
- Export comptable téléchargé directement en ZIP, sans passer par le partage.

![Nouveau menu sur ordinateur](nouveau-menu-ordinateur.png)
![« Plus » sur téléphone](nouveau-menu-telephone.png)
![Tableau de bord sur ordinateur](ordinateur-accueil.png)
![Vérification d'une facture sur ordinateur](ordinateur-verification.png)
![Planning sur ordinateur](ordinateur-planning.png)

### Interface en arabe (réalisé)

L'application se lit en français ou en arabe, au choix de chaque utilisateur : sur l'écran de connexion et dans Réglages > Langue. Le choix est gardé sur l'appareil.

- Tous les écrans sont traduits et passent de droite à gauche (menus, flèches, tableaux, graphiques).
- Mois à la tunisienne (جانفي، فيفري…), montants en د.ت ; les chiffres restent latins, comme sur les factures et les tickets.
- Les textes envoyés par le serveur sont traduits sur le téléphone : rôles, activités, catégories de charges créées à l'inscription, modes de paiement, messages d'erreur, alertes du planning et du planning généré.
- Police arabe (Noto Sans Arabic) livrée avec l'application : l'affichage ne dépend pas du téléphone.
- Restent en français : ce que saisit l'utilisateur (produits, fournisseurs, noms des services) et le texte du résumé du soir.

![Application en arabe](arabe.png)

### Mode hors ligne (réalisé)

Le réseau tombe souvent dans un café ; l'application continue de servir :

- Chaque écran consulté est gardé sur l'appareil. Sans réseau, il s'affiche avec les dernières données reçues, et un bandeau l'indique (« Hors ligne : données du 5 déc. à 15:15 »).
- Les photos de factures et de tickets Z, les charges et les pertes saisies sans réseau attendent sur le téléphone. Elles partent automatiquement dès que le serveur répond, même après avoir fermé l'application, et toujours sur le compte de la personne qui les a saisies.
- Le bandeau compte les envois en attente ; le toucher réessaie tout de suite. Un envoi refusé par le serveur au retour du réseau est signalé avec la raison.
- Une demande restée sans réponse (serveur lent) n'est pas renvoyée automatiquement, pour ne pas créer de doublon.
- À la déconnexion, les données gardées sur l'appareil sont effacées.

### Saisie vocale (réalisé)

Depuis le Stock (« Dire une perte ») ou les Charges (micro en haut), on dit la phrase ; l'application propose la saisie, qu'on vérifie avant d'enregistrer.

- Pertes : « 2 litres de lait renversés », « une bouteille de sirop cassée », « 500 g de café périmé ». Le produit est retrouvé dans le stock, la quantité convertie (litres, kilos, bouteilles selon la contenance du produit), le motif proposé (renversé, casse, périmé, offert).
- Petites dépenses : « payé la bouteille de gaz 25 dinars », « recharge Ooredoo 15 dinars 500 ». Montant, libellé et catégorie sont proposés ; la dépense est notée payée en espèces le jour même, modifiable.
- La phrase reste modifiable au clavier, et sert de saisie quand la dictée n'est pas disponible sur l'appareil.
- La compréhension se fait sur le téléphone : elle marche aussi hors ligne, l'enregistrement attend alors le retour du réseau.
- Dictée en français ou en arabe selon la langue de l'application ; les mots tunisiens courants sont reconnus (تكب، تكسر، خلصت، دينار…), les noms de produits restent ceux du stock.


### Feuille de route

| Ordre | Fonctionnalité | Pourquoi maintenant |
| --- | --- | --- |
| 1 | Équipe et planning | Réalisé |
| – | Version ordinateur | Réalisé |
| 2 | Comptes multiples et résumé du soir | Réalisé |
| 3 | Personnel et paie : salaires et avances | Réalisé |
| 4 | Planning généré par règles de gestion | Réalisé |
| – | Commande express à table (plan de salle, ticket, stock) | Demandée ; le ticket fiscal dépend de la voie choisie (caisse homologuée ou homologation de Mhasbi) |
| 5 | Marges et alerte de hausse de prix | Rapides : recettes et factures existent déjà |
| 6 | Achats et fournisseurs | Bon de commande, consignes, avoirs |
| 7 | Péremption et invendus | Épiceries et boulangeries |
| 8 | Obligations fiscales tunisiennes | À valider avec un comptable |
| 9 | Arabe, mode hors ligne, saisie vocale | Réalisé |
| Plus tard | Crédit clients | Moins prioritaire pour le moment |
| Plus tard | Chèques et traites, caisse au quotidien | Moins prioritaire pour le moment |

## Modèle commercial

L'application est vendue par abonnement mensuel à plusieurs cafés, avec un prix qui augmente avec l'espace de stockage qu'occupent les données de chaque café et le nombre de documents qu'il scanne.

- Chaque établissement est un compte, avec ses accès (propriétaire, gérant, employés) ; ses données ne sont visibles que par eux.
- L'espace se mesure automatiquement pour chaque compte : photos des factures et des bordereaux, et données de la base.
- Des paliers fixes plutôt qu'un prix à l'unité, pour que le gérant connaisse son coût à l'avance.

| Palier | Espace de stockage utilisé | Documents scannés par mois | Prix mensuel TTC (dinars tunisiens) |
| --- | --- | --- | --- |
| Démarrage | Compte vide, aucun document | Aucun | 4,900 |
| Essentiel | Jusqu'à 500 Mo | Jusqu'à 80 | 19,900 |
| Standard | Jusqu'à 1 Go | Jusqu'à 150 | 39,900 |
| Grand compte | Plus de 1 Go | Jusqu'à 300 ; au-delà, sur devis | 69,900 |

Le café paie le palier le plus élevé entre son espace de stockage et ses scans du mois. Un document est une facture ou un bordereau, quel que soit son nombre de pages. Un café actif scanne environ 70 documents par mois (40 factures, 30 clôtures) et tient donc dans le palier Essentiel.

- Le gérant voit dans son espace l'espace de stockage utilisé, ses scans du mois et son palier.
- Au dépassement d'un palier, il est prévenu avant tout changement de prix.
- Un mois d'essai gratuit, avec toutes les fonctionnalités et jusqu'à 80 documents scannés, permet de tester avec ses propres factures avant le premier paiement. À 0,09 DT par document au plus, un essai coûte au maximum 7 DT de lecture.
- L'espace compté est celui des documents en ligne. Pour descendre de palier, le gérant peut archiver ou supprimer ses anciens documents.
- Archiver un document télécharge ses images dans une archive, les retire de l'espace en ligne et garde les données lues (lignes, quantités, prix) pour l'historique et les statistiques.
- Avant tout archivage ou suppression, l'application rappelle que les factures doivent être conservées pour la comptabilité et propose de télécharger l'archive.

## Rentabilité

Le stockage ne coûte presque rien : le vrai coût variable est la lecture de chaque document. Avec une lecture bon marché, l'infrastructure est couverte dès 8 cafés ; avec un service spécialisé à 0,10 $ par document, il en faut 42, et le palier Essentiel perd de l'argent.

Hypothèses : prix TTC avec la TVA tunisienne de 19 %, 1 € = 3,342 DT et 1 $ = 2,969 DT (cours BCT du 5 novembre 2026), frais de paiement de 2 %. Un café actif scanne 40 factures et 30 clôtures par mois, soit 70 documents et 100 pages.

### Coûts fixes mensuels

| Poste | Coût estimé | En dinars |
| --- | --- | --- |
| Serveurs : 2 VPS OVHcloud (application, base de données, file de tâches) et sauvegardes | 30 € HT | 100 DT |
| Nom de domaine, e-mail | 5 € HT | 17 DT |
| Compte développeur Apple (99 $ par an) | 8,25 $ | 24 DT |
| Total | | 141 DT par mois |

Le compte Google Play coûte 25 $ une seule fois. Ces montants n'incluent ni le développement, ni la maintenance, ni le marketing.

### Coûts variables par café actif

| Poste | Coût par mois | En dinars |
| --- | --- | --- |
| Stockage des images (environ 50 Mo ajoutés par mois) | Négligeable | Moins de 0,1 DT |
| Lecture, option A : service spécialisé factures (0,10 $ par document) | 7 $ | 20,8 DT |
| Lecture, option B : reconnaissance de texte simple (1,50 $ pour 1 000 pages) et extraction par notre code | 0,15 $ | 0,45 DT |
| Paiement en ligne (Konnect ou ClicToPay) | 1,5 à 2,5 % du prix | 2 % retenus |

À 50 Mo par mois, un café actif atteint 500 Mo en 10 mois environ et 1 Go en 20 mois : il monte naturellement de palier avec le temps.

### Marge par palier

Les prix en ,900 DT sont habituels en Tunisie. Marges calculées pour un café actif à 70 documents par mois.

| Palier | Prix TTC | Prix HT | Marge par café, option B | Marge par café, option A |
| --- | --- | --- | --- | --- |
| Démarrage (compte vide) | 4,900 DT | 4,12 DT | 4,02 DT | 4,02 DT |
| Essentiel (jusqu'à 500 Mo) | 19,900 DT | 16,72 DT | 15,88 DT | −4,46 DT |
| Standard (jusqu'à 1 Go) | 39,900 DT | 33,53 DT | 32,29 DT | 11,95 DT |
| Grand compte (plus de 1 Go) | 69,900 DT | 58,74 DT | 56,90 DT | 36,56 DT |

Marge = prix HT − frais de paiement − coût de lecture. Un compte vide ne scanne rien et n'a donc pas de coût de lecture.

### Seuil de rentabilité

Hypothèse de répartition des cafés : 20 % Démarrage, 50 % Essentiel, 25 % Standard, 5 % Grand compte. La marge moyenne est alors de 19,66 DT par café avec l'option B et de 3,39 DT avec l'option A.

| Cafés abonnés | Résultat mensuel, option B | Résultat mensuel, option A |
| --- | --- | --- |
| 10 | +55 DT | −108 DT |
| 25 | +350 DT | −57 DT |
| 50 | +842 DT | +28 DT |
| 100 | +1 825 DT | +198 DT |
| 200 | +3 791 DT | +536 DT |

- Seuil pour couvrir l'infrastructure : 8 cafés avec l'option B, 42 avec l'option A.
- Chaque tranche de 1 000 DT de charges mensuelles en plus (maintenance, marketing, rémunération) demande environ 51 cafés de plus avec l'option B, 295 avec l'option A.

### Recommandations

- Le prix de la lecture décide de la rentabilité : l'agent de test compare aussi le coût par document. Objectif : moins de 0,09 DT par document (environ 0,03 $), pour garder au moins 10 DT de marge sur le palier Essentiel.
- Le stockage ne reflète pas les coûts : le quota de scans par palier protège la marge, car un café qui scanne beaucoup passe au palier suivant même s'il archive souvent. Les quotas supposent un coût de lecture de 0,09 DT par document au plus.
- Les coûts sont en euros et en dollars, les prix en dinars : une baisse du dinar augmente les coûts. Revoir les prix une fois par an.
- Pour encaisser en dinars, le paiement passe par une passerelle tunisienne (Konnect ou ClicToPay) plutôt que par Stripe.

Sources : [Google Document AI, tarifs](https://cloud.google.com/document-ai/pricing) · [Cours BCT du 5 novembre 2026, La Presse](https://www.lapresse.tn/taux-de-change/) · [OVHcloud, gamme VPS 2027](https://blog.ovhcloud.com/vps-2027/) · [Paiement en ligne en Tunisie, Kolonell](https://kolonell.com/en/blog/online-payments-for-a-business-in-tunisia-fees-integration-2026) · [TVA en Tunisie, PwC](https://taxsummaries.pwc.com/Tunisia/Corporate/Other-taxes)

## Exigences non fonctionnelles

L'application doit fonctionner sur le téléphone du gérant, derrière le comptoir, en moins d'une minute par scan.

| Exigence | Attendu |
| --- | --- |
| Support | Application mobile (iOS et Android) pour scanner ; la même application dans le navigateur, adaptée à l'ordinateur |
| Prise de vue | Recadrage automatique, détection du flou, plusieurs pages par document |
| Lecture | Factures imprimées et manuscrites ; chaque champ incertain est signalé, jamais validé seul |
| Temps de traitement | Résultat de lecture affiché en moins de 30 secondes par page |
| Hors connexion | Les photos sont gardées sur le téléphone et envoyées au retour du réseau |
| Données | Isolation stricte entre cafés ; sauvegarde quotidienne |
| Conservation | Images conservées tant que le gérant ne les archive ou ne les supprime pas ; rappel des obligations comptables avant toute suppression |
| RGPD | RGPD et loi tunisienne n° 2004-63 : hébergement en Europe, export et suppression des données à la demande du café (détail dans Sécurité et protection des données) |
| Sécurité | Un compte par café, tenu par le gérant ; journal des modifications |
| Langue | Français pour la première version |

## Sécurité et protection des données

L'application traite peu de données personnelles, mais des données commerciales sensibles (achats, ventes, marges) : les deux sont protégées par la loi applicable et par la configuration des serveurs.

### Protection des données personnelles

- Données personnelles traitées : nom, e-mail et téléphone du gérant, informations de facturation. Les clients du menu QR ne laissent aucune donnée : pas de compte, pas de traceur publicitaire.
- Cadre légal : le RGPD, puisque l'hébergement est en Europe, et la loi tunisienne : loi organique n° 2004-63, contrôlée par l'INPDP. Un nouveau projet de loi est examiné au Parlement tunisien : à suivre.
- Démarches auprès de l'INPDP : déclaration du traitement et autorisation du transfert des données hors de Tunisie, l'hébergement étant en Europe. À confirmer avec un juriste.
- Droits du gérant : accès, correction, export et suppression de ses données depuis son espace. Un compte supprimé est effacé sous 30 jours, sauvegardes comprises.
- Seules les données utiles sont collectées, avec une durée de conservation fixée pour chacune et un registre des traitements tenu à jour.
- Politique de confidentialité et conditions d'utilisation acceptées à l'inscription.
- Contrats de sous-traitance avec l'hébergeur et le service de lecture : les documents restent en Europe si possible et ne servent jamais à entraîner leurs modèles.
- En cas de fuite de données : notification à l'autorité dans les 72 heures prévues par le RGPD et information des gérants concernés.

### Sécurité des serveurs et de l'application

- Chiffrement partout : HTTPS pour tous les échanges ; base de données, images et sauvegardes chiffrées.
- Isolation entre cafés vérifiée à chaque requête, avec des tests automatiques qui tentent d'accéder aux données d'un autre café.
- Connexion sécurisée : mots de passe hachés, double authentification proposée, blocage après plusieurs échecs, sessions qui expirent.
- Serveurs fermés : pare-feu qui n'ouvre que le web, accès d'administration par clé uniquement, base de données jamais exposée sur Internet, mises à jour de sécurité automatiques.
- Photos des factures jamais publiques : liens d'accès temporaires, valables quelques minutes.
- Clés d'accès et mots de passe des services hors du code, dans des variables d'environnement protégées.
- Sauvegardes quotidiennes chiffrées, gardées sur un autre site ; restauration testée chaque mois.
- Journaux d'accès et alertes en cas d'activité anormale.
- Bibliothèques de Symfony et Flutter surveillées et mises à jour ; tests de sécurité sur les failles web les plus courantes (OWASP Top 10) avant chaque version, et audit externe avant l'ouverture aux autres cafés.
- Le menu QR public n'affiche que le nom du café, les articles et les prix.

Sources : [Forum Chawki Gaddes sur la loi 2004-63 et l'INPDP, La Presse via AllAfrica, octobre 2026](https://fr.allafrica.com/stories/202610040003.html) · [Projet de loi sur les données personnelles, AllAfrica, août 2025](https://fr.allafrica.com/stories/202508050456.html)

## Architecture technique

Le code suit le modèle MVC : un seul backend sert l'application mobile de scan et le tableau de bord web, et la lecture des documents tourne à part, en tâche de fond.

### Organisation MVC

| Couche | Rôle | Exemples dans l'application |
| --- | --- | --- |
| Modèle | Les données et leurs règles de cohérence | Café, Produit, Fournisseur, Recette, Facture, Ligne de facture, Lot, Clôture, Ligne de vente, Mouvement, Charge, Paiement, Compte de trésorerie, Abonnement |
| Vue | Ce que voit l'utilisateur | Pages web du tableau de bord ; menu public du QR code ; réponses JSON pour l'application mobile |
| Contrôleur | Reçoit une action, appelle la logique, renvoie la vue | Factures (envoi, validation), Clôtures, Stock, Statistiques, Comptabilité, Trésorerie, Rapports, Menu, Abonnement |

Une couche de services, entre contrôleurs et modèles, porte les calculs métier : conversion des ventes en ingrédients, valorisation PEPS, CMUP ou DEPS, statistiques. Les contrôleurs restent légers et ces calculs se testent indépendamment.

### Composants

| Composant | Rôle | Technologie retenue |
| --- | --- | --- |
| Application mobile | Prise de vue, envoi, écrans de vérification, mode hors ligne | Flutter : une seule base de code pour iOS et Android, bonne gestion de la caméra |
| Backend MVC | Contrôleurs, services, modèles ; API pour le mobile ; pages du tableau de bord | Symfony (PHP) |
| File de tâches | Traite les scans en arrière-plan sans bloquer l'utilisateur | File de tâches du framework (Symfony Messenger) avec Redis |
| Service de lecture | Extrait les lignes des factures et bordereaux, avec un score de confiance par champ | Modèle d'IA de vision ou service spécialisé dans les factures, à comparer sur de vrais documents |
| Base de données | Données de tous les cafés, isolées par identifiant de café | PostgreSQL |
| Stockage des images | Photos des factures et des bordereaux | Stockage objet compatible S3, hébergé en Europe |
| Paiement | Abonnements et facturation des cafés | Passerelle tunisienne en dinars : Konnect ou ClicToPay |
| Notifications | Alertes de seuil, documents à valider | Push mobile et e-mail |
| Hébergement | Serveurs, sauvegardes | Hébergeur européen, par exemple OVHcloud ou Scaleway |

### Traitement d'un scan

1. Le mobile envoie les images ; le backend les range dans le stockage et crée une tâche.
2. La tâche envoie les images au service de lecture et reçoit les lignes structurées avec leur score de confiance.
3. Le backend applique les correspondances connues (désignation fournisseur → produit, libellé de caisse → recette) et place le document « à vérifier ».
4. Après validation, le service de stock enregistre les mouvements et recalcule les statistiques.

### Choix techniques

- Framework backend : Symfony (PHP), qui suit nativement le modèle MVC.
- Application mobile : Flutter, une seule base de code pour iOS et Android.
- Service de lecture : à choisir après un test comparatif sur de vraies factures et de vrais bordereaux, manuscrits compris.

### Schéma d'architecture

```
  Appli mobile (Flutter)            Navigateur web
  photos, vérification,             tableau de bord du gérant,
  mode hors ligne                   menu public du QR code
          |                                  |
          | API JSON                         | pages web
          v                                  v
+------------------------------------------------------------------+
|  Backend MVC – Symfony (PHP)                                     |
|                                                                  |
|   Vues  <---  Contrôleurs  --->  Services métier  --->  Modèles  |
|   (pages,     (Facture, Clôture,  (recettes,           (Café,    |
|    JSON)       Stock, Stats,       valorisation,        Produit, |
|                Menu, Abonnement)   statistiques)        Lot...)  |
+------------------------------------------------------------------+
     |               |                    |                  |
     | crée une      |                    |                  |
     | tâche         v                    v                  v
     v          Stockage images      PostgreSQL         Paiement en ligne
File de tâches  (S3, Europe)         (données isolées   (Konnect, ClicToPay)
(Redis)                               par café)
     |                                                 Notifications
     v                                                 (push, e-mail)
Lecture des scans
(IA de vision ou service factures)
```

Le mobile et le navigateur passent par les mêmes contrôleurs ; chaque scan devient une tâche de fond confiée au service de lecture, puis attend la validation de l'utilisateur.

## Ergonomie et design

Un designer UX/UI conçoit les parcours et les écrans avant le développement, et chaque écran clé est testé avec de vrais gérants de café avant d'être codé.

### Rôle du designer

| Étape | Livrable | Moment |
| --- | --- | --- |
| Comprendre les usages | Observation dans quelques cafés ; profil type du gérant | Avant le développement |
| Parcours | Parcours scan de facture, clôture de caisse, consultation du stock | Avant le développement |
| Maquettes | Maquettes fil de fer, puis maquettes graphiques et prototype cliquable (Figma) | Avant le développement |
| Tests utilisateurs | Tests du prototype avec des gérants, ajustements | Avant le développement, puis à chaque version |
| Charte et composants | Couleurs, typographie, boutons et écrans types réutilisables par les développeurs | Pendant le développement |

### Principes d'ergonomie

- Scanner un document en trois gestes au plus : ouvrir, photographier, envoyer.
- Boutons larges, utilisables d'une main, debout derrière le comptoir.
- Écran de vérification avec l'image et les lignes lues côte à côte ; les champs incertains ressortent en couleur et se corrigent d'un appui.
- Vocabulaire du métier (livraison, clôture, casse), jamais de jargon technique.
- Tableau de bord lisible en un coup d'œil : quelques chiffres clés en haut, le détail en dessous.
- Un retour visible à chaque étape : envoi en cours, lecture terminée, stock mis à jour.
- Accessibilité : contrastes et tailles de texte conformes au niveau AA des WCAG.

### Style graphique

L'interface doit être simple à utiliser, ergonomique et professionnelle, dans une ambiance neutre et moderne.

- Écrans épurés : une action principale par écran, peu d'éléments, beaucoup d'espace.
- Palette neutre et moderne : fonds blancs et gris clairs, textes gris foncé, du bleu comme couleur d'accent pour les actions (boutons, liens, éléments sélectionnés) et des couleurs réservées aux alertes (rupture, champ à vérifier).
- Une seule police lisible, des chiffres bien alignés dans les tableaux et les statistiques.
- Icônes simples et cohérentes, toujours accompagnées d'un libellé.
- Même apparence sur le mobile, le tableau de bord web et le menu QR code.
- La nuance exacte de bleu et le logo sont choisis avec le designer, puis réunis dans la charte graphique.

## Tests et café pilote

Un café pilote fournit de vraies factures et de vrais bordereaux, et un agent de test automatique rejoue tous les tests à chaque nouvelle version de l'application.

### Café pilote

- Un café pilote participe au projet dès la conception.
- Il fournit un échantillon de factures de ses fournisseurs, manuscrites comprises, et les bordereaux de plusieurs clôtures.
- Pour chaque document, la bonne valeur de chaque champ est saisie une fois et sert de référence.
- Il utilise ensuite l'application en conditions réelles avant l'ouverture aux autres cafés.

### Agent de test automatique

- Il rejoue tous les documents de référence sur le service de lecture et compare chaque champ lu à la valeur attendue.
- Il produit un rapport : part des champs lus correctement, part des documents qui passeraient sans correction, erreurs par fournisseur.
- Il départage les services de lecture candidats sur les mêmes documents.
- Il exécute aussi les tests du code : sorties de stock par recette, valorisation PEPS, CMUP et DEPS, cumul de plusieurs caisses, sirops à la dose, statistiques, comptabilité (TVA, compte de résultat), trésorerie, menu QR code.
- Il se lance à chaque nouvelle version : une version qui dégrade les résultats n'est pas mise en ligne.

## Périmètre de la première version

La première version couvre la boucle complète facture → stock → clôture → statistiques pour un café pilote ; le reste vient ensuite.

| Fonctionnalité | Première version | Plus tard |
| --- | --- | --- |
| Scan des factures imprimées et vérification | Oui | |
| Scan des factures manuscrites | Oui, avec vérification systématique | Amélioration continue de la lecture |
| Correspondance produits fournisseurs | Oui | |
| Scan du bordereau multipage | Oui | |
| Fiches recettes | Oui | Suggestion automatique de recettes types |
| Stock et alertes de seuil | Oui | |
| Tableau de bord | Chiffre d'affaires, ventes par article, consommation | Marges, prix d'achat, comparaison entre cafés |
| Inventaire et écarts | Oui | |
| Abonnements et paiement en ligne | Paliers simples | Facturation automatique au volume |
| Commandes fournisseurs | Non | Bon de commande proposé quand un seuil est atteint |
| Connexion aux caisses récentes | Non | Import direct des ventes |
| Menu en ligne par QR code | Oui : menu, catégories, prix | Masquage automatique des articles en rupture |
| Comptabilité | Journaux d'achats et de ventes, frais généraux, TVA, export pour le comptable | Export direct vers les logiciels des comptables |
| Trésorerie et états de gestion | Soldes, contrôle de caisse, échéancier, compte de résultat simplifié, coût matière | Prévision de trésorerie, rentabilité du menu, résumé hebdomadaire par e-mail |
| Plusieurs activités (café, restaurant, boulangerie, épicerie, boutique) | Oui, catalogue de départ par activité | |
| Lecture automatique des documents | Oui (Claude), saisie manuelle si le service est indisponible | Validation sur les documents du café pilote |
| Équipe et planning | Oui | Pointage, congés, échanges de service |
| Fonctionnalités complémentaires | | Dans l'ordre de la feuille de route (section « Fonctionnalités complémentaires ») |

## Points ouverts

- [ ] Service de lecture : Claude est branché ; confirmer la qualité sur les documents du café pilote avec l'agent de test.
- [ ] Droit du travail tunisien : durée maximale du travail et repos entre deux services, pour ajouter les alertes correspondantes au planning.
- [ ] Cafés clients en Tunisie : vérifier les règles tunisiennes sur la valorisation des stocks, la conservation des factures et la protection des données, ce document s'appuyant sur les règles françaises.
- [ ] Démarches auprès de l'INPDP (déclaration du traitement, transfert des données vers l'Europe) à confirmer avec un juriste tunisien.
- [ ] Régime fiscal des cafés clients (forfaitaire ou réel) : il détermine si la partie TVA s'applique.
- [ ] Format d'export attendu par les comptables tunisiens.
- [ ] Homologation de Mhasbi comme caisse (voie B du ticket fiscalisé) : lire le texte intégral de l'arrêté du 14 octobre 2025 (JORT n° 125) et le décret n° 2019-1126, relever les exigences de la plateforme d'homologation du ministère des Finances, puis chiffrer le travail et les délais.
