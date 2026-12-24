# Les tableaux de bord de Mhasbi aident-ils à décider ?

Décembre 2026. Évaluation faite par un agent IA, expert en analyse de données pour cafés et restaurants. Il a lu le code de l'application et du serveur. Il n'a rien modifié.

Ce rapport ne reprend pas `docs/EVALUATION.md`. Il regarde une seule question : **en ouvrant un écran, le propriétaire sait-il quoi faire ?**

---

## 1. Comment les notes sont données

Chaque écran a une note sur 10. Elle vient de 5 critères. Le premier compte le plus.

| Critère | Poids | Question posée |
|---|---|---|
| **Aide à la décision** | **40 %** | L'écran dit-il quoi faire (commander, changer un prix, retirer un plat, ajuster l'équipe, baisser une charge) ? Ou montre-t-il seulement des chiffres ? |
| Justesse des calculs | 25 % | Les chiffres sont-ils justes ? (hors taxe ou toutes taxes, coûts, périodes, moyennes, jours sans vente) |
| Lisibilité | 15 % | Le chiffre important se voit-il tout de suite ? Est-il comparé à quelque chose (semaine d'avant, objectif) ? |
| Fraîcheur et fiabilité | 10 % | Les chiffres sont-ils à jour ? Peut-on leur faire confiance ? |
| Adaptation au rôle | 10 % | Le propriétaire, le gérant et l'employé voient-ils ce qui leur sert, sans plus ? |

Quelques mots utilisés dans ce rapport :
- **HT** : hors taxe, sans la TVA. **TTC** : toutes taxes comprises, le prix payé par le client.
- **Marge** : ce qui reste d'une vente après le coût des ingrédients.
- **Coût matière** : la part du prix de vente dépensée en ingrédients.
- **Coût du personnel** : salaires et charges sociales, en part du chiffre d'affaires.
- **Prime cost** (coût principal) : coût matière + coût du personnel. C'est le chiffre que surveillent les restaurateurs.
- **Seuil de rentabilité** : le chiffre d'affaires minimum pour payer toutes les charges du mois.
- **Ticket moyen** : ce que dépense un client en moyenne.

---

## 2. Les notes en bref

| Écran | Pour qui | Décision possible | Le dit-il clairement ? | Note |
|---|---|---|---|---|
| Accueil | Propriétaire, gérant | Finir la journée, commander, traiter les alertes | Oui pour les tâches, non pour l'argent | **6,5** |
| Analyses › Vue d'ensemble et « Pour décider » | Propriétaire | Pousser un jour faible, relancer un produit | En partie | **6,5** |
| Analyses › Produits | Propriétaire | Retirer ou relancer un produit | Non, chiffres seuls | **5** |
| Analyses › Objectifs du jour | Gérant, serveurs | Motiver l'équipe sur un produit | Oui | **6,5** |
| Analyses › Comparer et agir | Propriétaire | Vendre plus un jour donné, relancer des produits | Oui | **7** |
| Analyses › Types et saisons | Propriétaire | Préparer le stock de la saison | Oui, en une phrase | **5,5** |
| Analyses › Marges | Propriétaire | Changer un prix, baisser une charge | Pas assez, et calculs à revoir | **5** |
| Analyses › Classement de la carte | Propriétaire | Changer un prix, retirer un plat | Oui | **6** |
| Analyses › Calendrier tunisien | Propriétaire | Préparer Ramadan, Aïd, vacances | Oui | **6,5** |
| Analyses › Tableaux des ventes | Propriétaire, comptable | Aucune : c'est un export | Non (normal) | **4,5** |
| Bilan du mois | Propriétaire | Baisser une charge, revoir un prix | En partie | **6** |
| Espace Comptabilité (tableau) | Propriétaire | Aucune claire | Non, et chiffres trompeurs | **4,5** |
| Banque et caisse | Propriétaire | Payer, retarder un paiement | En partie | **6** |
| Déclaration de TVA | Propriétaire, comptable | Payer la TVA à temps | Oui | **7** |
| Anti-fuite | Propriétaire, gérant | Recompter, former, surveiller un service | Oui | **7,5** |
| Ma journée, Résumé de la journée, Résumé du soir | Propriétaire, gérant | Vérifier la caisse, corriger un oubli | Oui | **6,5** |
| Briefing du matin (Pastrami) | Tous | Fermer la caisse oubliée, compter le stock, commander | Oui, avec boutons | **7,5** |
| Espace RH (tableau), regard rapide | Propriétaire | Payer, répondre aux demandes | Oui | **6,5** |

**Note globale : 6/10.**

En une phrase : l'application dit très bien **ce qu'il faut faire aujourd'hui** (tâches, oublis, stock bas, fuites). Elle dit mal **comment gagner plus d'argent**. Presque toutes les pistes parlent de chiffre d'affaires, rarement de marge. Et le même chiffre n'a pas la même valeur d'un écran à l'autre.

---

## 3. Le problème principal : un même chiffre, plusieurs valeurs

Le « chiffre d'affaires » n'est pas calculé de la même façon partout. Le propriétaire voit donc des montants différents pour la même journée :

| Écran | Ce qui est compté |
|---|---|
| Accueil | Ventes **validées** seulement, TTC, **moins** les remises partenaires |
| Analyses (toutes les vues de vente) | Ventes validées **et à vérifier**, somme des lignes de ticket, remises partenaires **non** retirées |
| Calendrier tunisien | Ventes validées, TTC, remises partenaires **non** retirées |
| Bilan du mois, Comptabilité | Ventes validées, **HT**, moins les remises |
| Marges | Ventes validées, HT, remises partenaires **non** retirées |

Conséquences :
- **L'objectif du jour n'est pas le même** sur l'Accueil et dans « Objectifs du jour ». Les deux disent « moyenne des 4 derniers mêmes jours », mais pas sur les mêmes ventes.
- Pour un café qui envoie des photos de tickets, une ligne sans montant compte pour 0 dans les Analyses, mais pas sur l'Accueil.
- Un écart crée le doute. Quand on doute d'un chiffre, on ne décide plus avec.

Les écrans le disent parfois (« dont X à vérifier, pas encore compté sur l'Accueil »). C'est honnête, mais ça ne règle pas le problème.

---

## 4. Écran par écran

### 4.1 Accueil — 6,5/10

**Ce qu'il montre.** Une salutation et une phrase (« X de ventes validées, Y % de l'objectif du jour »). Une liste « À faire maintenant » : commandes de table, documents à vérifier, finir la journée, fuites probables, demandes de l'équipe, réservations, contrats, paiements en retard. Puis des tuiles qu'on peut ranger : ventes (jour, 7 jours, 30 jours, comparées à la période d'avant), jours forts (5 semaines), meilleurs articles, ventes par catégorie, banque et caisse, stock à surveiller, anti-fuite, équipe du jour, « En une phrase », fil de la journée, paiements sous 3 jours.

**Décision.** Très bonne pour les **tâches du jour** : chaque alerte ouvre le bon écran. Faible pour **l'argent** : on voit combien on vend, pas combien on gagne. Rien ne dit « montez le prix du cappuccino » ou « vous avez trop de monde le mardi matin ».

**Détail de la note.** Aide à la décision 7, calculs 6, lisibilité 7, fraîcheur 5, rôle 5.

**Défauts trouvés.**
- **Certain.** Pour un gérant qui ne voit pas l'argent, l'historique de 63 jours est refusé par le serveur (plus de 30 jours). L'écran l'ignore sans le dire. Résultat : « 30 jours » reste vide, « Vos jours forts » dit « Pas encore assez de jours » et il n'y a plus d'objectif du jour. Le gérant croit qu'il manque des données.
- **Certain.** La tuile Anti-fuite affiche « Aucune fuite ce mois. Stock et caisse tombent juste. Bravo à l'équipe » même quand **aucun stock n'a été compté**. L'écran Anti-fuite, lui, a été corrigé (« Pas encore mesuré »). La tuile ne l'a pas été.
- **Certain.** Si les tickets sont photographiés, les ventes du jour restent à 0 tant que le gérant n'a pas validé la clôture. Le gros chiffre de l'écran reste donc vide toute la journée. (En mode caisse, la vente est validée tout de suite : pas de souci.)
- Le ticket moyen n'est pas sur l'Accueil. En mode caisse, le nombre de tickets est connu, mais le ticket moyen n'est jamais calculé.
- Trop de tuiles (13). Les plus utiles pour décider (marge, coût matière) n'y sont pas.

**Préconisations.**
- Urgent, petit : corriger la tuile Anti-fuite (« Stock pas encore compté »).
- Urgent, petit : pour le gérant sans l'argent, demander 30 jours au plus, ou masquer « 30 jours » et « Jours forts » avec un message clair.
- Important, moyen : une tuile « Que faire cette semaine », en haut, avec 3 décisions chiffrées au plus. Par exemple : « Le cappuccino a perdu 0,300 DT de marge depuis la hausse du lait : passez-le à 3,800 DT » ; « Mardi matin : 2 serveurs pour 180 DT de ventes, gardez-en 1 » ; « Commandez 6 litres de lait avant jeudi ».
- Important, moyen : une tuile « Marge de la semaine » (marge brute, coût matière %, comparée à la semaine d'avant).
- Plus tard, petit : ticket moyen et nombre de clients automatiques en mode caisse.

### 4.2 Analyses › Vue d'ensemble et « Pour décider » — 6,5/10

**Ce qu'il montre.** Les ventes du mois, la comparaison avec les mêmes jours du mois dernier, la fin de mois prévue, la moyenne par jour, le meilleur jour. Puis un bloc « Pour décider » : objectif du mois, cette semaine contre la semaine d'avant, produits à relancer, jour à renforcer, stock de la saison, vendre plus à chaque table. Puis les 12 derniers mois, les jours forts, les meilleurs articles, les catégories.

**Décision.** Le bloc « Pour décider » est la bonne idée : il donne des pistes chiffrées (« Vendre X par jour pendant les N jours qui restent »). Mais toutes les pistes visent le **chiffre d'affaires**, pas la marge. Vendre 5 desserts de plus ne dit pas combien on gagne en plus.

**Détail de la note.** Aide à la décision 7, calculs 5,5, lisibilité 6, fraîcheur 7, rôle 7.

**Défauts trouvés.**
- **Certain.** La fin de mois prévue et la tendance comptent la journée en cours comme une journée entière. À midi, la prévision est donc trop basse et la tendance paraît en baisse.
- **Certain.** L'objectif du mois est toujours « mois précédent + 5 % ». Il ne tient pas compte de la saison ni du Ramadan. Après un bon mois de juillet, l'objectif d'août peut être irréaliste ; après Ramadan, trop facile.
- **Certain.** « 5 desserts de plus par jour » est multiplié par 30 jours, même si le café ouvre 26 jours par mois.
- Le bloc « Pour décider » répète l'onglet « Comparer et agir ».

**Préconisations.**
- Important, petit : prévision calculée sur les jours terminés.
- Important, moyen : objectif du mois fondé sur le même mois de l'an dernier quand il existe, et sur le calendrier tunisien.
- Important, moyen : chaque piste donne aussi le **gain en marge** (« +450 DT de ventes, soit +280 DT de marge »).

### 4.3 Analyses › Produits — 5/10

**Ce qu'il montre.** La liste des produits sur 12 mois, à trier par chiffre, quantité, hausse ou baisse, avec le détail mois par mois.

**Décision.** Aucune phrase « que faire ». Un produit « en baisse de 40 % » ne dit pas s'il faut le retirer, le relancer ou vérifier une rupture de stock. On ne voit pas sa marge à côté.

**Détail de la note.** Aide à la décision 3, calculs 6, lisibilité 6, fraîcheur 7, rôle 7.

**Défauts trouvés.**
- **Certain.** La tendance compare le mois en cours (journée en cours comprise) aux mêmes jours du mois d'avant : biais vers la baisse pendant la journée.
- **Certain.** En vente au poids, la quantité est comptée en grammes. Une pâtisserie vendue au poids affiche « 12 500 vendus ».

**Préconisations.**
- Important, petit : ajouter la marge par vente et la marge totale de chaque produit, et une étiquette (« à relancer », « à revoir », « à retirer »), reprise du Classement de la carte.
- Plus tard, petit : afficher les ventes au poids en kilos.

### 4.4 Analyses › Objectifs du jour — 6,5/10

**Ce qu'il montre.** Pour aujourd'hui : l'objectif en dinars, puis produit par produit, partagé entre les serveurs au planning.

**Décision.** Claire pour l'équipe : « vendre 30 cafés chacun ». Bonne idée pour motiver.

**Détail de la note.** Aide à la décision 7, calculs 6, lisibilité 7, fraîcheur 6, rôle 6.

**Défauts trouvés.**
- **Certain.** Le texte dit « arrondie au-dessus », mais le calcul arrondit au plus proche.
- **Certain.** L'objectif n'est pas le même que celui de l'Accueil (voir partie 3).
- Les objectifs portent sur les quantités. Ils ne poussent pas les produits à forte marge. On peut atteindre l'objectif en vendant surtout ce qui rapporte peu.
- L'onglet est réservé à ceux qui voient l'argent. Or c'est l'outil du gérant et des serveurs.

**Préconisations.**
- Urgent, petit : corriger le texte d'arrondi et aligner l'objectif sur celui de l'Accueil.
- Important, petit : mettre en tête 2 ou 3 produits « à pousser aujourd'hui », choisis parmi les plus rentables.
- Important, petit : ouvrir les objectifs en quantités (sans dinars) au gérant qui ne voit pas l'argent.

### 4.5 Analyses › Comparer et agir — 7/10

**Ce qu'il montre.** Des pistes (objectif du mois, produits en recul ou en hausse sur 4 semaines, jour le plus faible, panier). Puis une comparaison libre : jour, semaine, mois ou année, contre la période d'avant, la moyenne des 4 précédentes ou une date choisie, par famille, catégorie et produit.

**Décision.** C'est l'écran le plus tourné vers l'action. Chaque piste dit quoi faire (« formule du midi, soirée à thème », « suggestion des serveurs, ardoise, rupture de stock à vérifier »). La comparaison sur le même nombre de jours est juste.

**Détail de la note.** Aide à la décision 8, calculs 6, lisibilité 6,5, fraîcheur 7, rôle 7.

**Défauts trouvés.**
- **Certain.** Le gain du « jour le plus faible » est l'écart multiplié par 4. Un mois compte souvent 4 à 5 fois ce jour : c'est une approximation, à dire.
- Les pistes ne parlent que de ventes, pas de marge ni de charges.
- On ne peut pas comparer à « même période l'an dernier » en un clic (seulement avec « une autre date »).

**Préconisations.**
- Important, petit : bouton « Même période l'an dernier ».
- Important, moyen : nouvelles pistes fondées sur la marge et les charges (voir partie 6).

### 4.6 Analyses › Types et saisons — 5,5/10

**Ce qu'il montre.** Les ventes par type (plats, boissons, desserts…) et par saison sur 12 mois, et les produits qui se vendent mieux l'été ou l'hiver.

**Décision.** Une seule action, utile : « avant l'été, augmentez le stock de ces produits ». Le reste est descriptif.

**Détail de la note.** Aide à la décision 5, calculs 6, lisibilité 5, fraîcheur 6, rôle 7.

**Défauts trouvés.**
- Le Ramadan tombe en hiver ces années-ci. L'effet « hiver » mélange donc saison et Ramadan.
- Le classement en plats, boissons ou autres se fait sur le nom de la catégorie. Une catégorie « Spécialités » ou « Formules » tombe dans « Autres ». **À vérifier** sur les vraies cartes.

**Préconisations.**
- Plus tard, petit : retirer les jours de Ramadan du calcul des saisons.
- Plus tard, petit : laisser le propriétaire dire à quelle famille appartient chaque catégorie.

### 4.7 Analyses › Marges — 5/10

C'est l'écran demandé pour voir le gain par produit, par jour et par mois. L'idée est bonne. Les calculs ne sont pas encore fiables.

**Ce qu'il montre.** Pour un mois : ventes HT, coût des produits vendus, marge sur les produits, pertes, charges du mois, « Il reste » ou « Il manque ». Puis la marge par produit, par jour (avec « après charges ») et par famille (plats, boissons, autres).

**Décision.** Le tableau mène à une vraie décision : changer un prix, baisser une charge. Mais il ne la dit pas. Il n'y a pas de phrase « que faire », pas de repère (« un coût matière au-delà de 35 %, c'est trop »), pas de comparaison avec le mois d'avant.

**Détail de la note.** Aide à la décision 5, calculs 3, lisibilité 6, fraîcheur 6, rôle 8.

**Défauts trouvés.**
- **Certain.** Un produit **sans recette** compte avec un coût de 0. Toute sa vente compte comme marge, dans le total du mois, dans chaque jour et dans chaque famille. Un avertissement le dit, mais tout en bas de l'écran. Les totaux affichés en haut sont donc trop beaux.
- **Certain.** Les charges du mois entier sont divisées par les **jours déjà vendus**. Le 10 du mois, après 10 jours de vente, chaque jour porte un tiers des charges du mois. Chaque jour paraît très en perte. Le chiffre « marge à faire par jour pour couvrir les charges » est trois fois trop haut. Ce n'est juste qu'en fin de mois.
- **Certain.** Les remises partenaires ne sont pas retirées des ventes. La marge est un peu trop haute pour les cafés qui en font.
- **Certain.** Le coût de la recette est celui **d'aujourd'hui**, même pour un mois passé. Si le prix du lait a monté en mars, la marge de janvier est recalculée avec le prix de mars.
- **Certain.** Le « seuil de rentabilité » est donné en marge par jour, pas en chiffre d'affaires. Le propriétaire pense en ventes : « je dois vendre combien par jour ? ».
- **À vérifier.** Pour un article vendu au poids, si la ligne n'a pas de montant, le calcul fait « grammes × prix au kilo ».
- Ce « résultat » n'est pas le même que celui du Bilan du mois (qui retire les remises et compte le stock réellement sorti). Deux « Il reste » différents pour le même mois.

**Préconisations.**
- Urgent, petit : sortir les produits sans recette des totaux, ou compter pour eux un coût moyen de leur famille. Afficher en haut : « 18 % de vos ventes n'ont pas de recette : la marge n'est pas sûre ».
- Urgent, petit : répartir les charges sur les jours d'ouverture **prévus** du mois (par exemple 26), pas sur les jours déjà passés.
- Urgent, petit : retirer les remises partenaires.
- Important, petit : seuil de rentabilité en ventes (« il faut vendre 520 DT par jour pour payer les charges ; vous êtes à 480 DT »).
- Important, petit : repères colorés (coût matière, coût du personnel, prime cost) et une phrase « que faire » par produit et par famille.
- Important, moyen : fusionner avec le Bilan du mois (voir partie 7).

### 4.8 Analyses › Classement de la carte — 6/10

**Ce qu'il montre.** Sur 90 jours, chaque article avec recette est classé : « Vedette », « Gros vendeur peu rentable », « Rentable mais peu vendu », « Peu vendu, peu rentable ». Avec un conseil pour chaque classe.

**Décision.** Très bonne idée, et chaque classe dit quoi faire. C'est la méthode classique des restaurateurs.

**Détail de la note.** Aide à la décision 7, calculs 4,5, lisibilité 7, fraîcheur 6, rôle 8.

**Défauts trouvés.**
- **Certain.** Tous les articles sont comparés ensemble : un café express (vendu 500 fois, 1 DT de marge) et un plat (vendu 50 fois, 8 DT de marge). Résultat : presque toutes les boissons sont « gros vendeurs peu rentables » et presque tous les plats « rentables mais peu vendus ». La méthode se fait normalement **famille par famille** (boissons chaudes entre elles, plats entre eux).
- **Certain.** En vente au poids, les quantités sont en grammes. Un gâteau vendu au poids pèse des milliers de « ventes ». Il fausse la popularité et la marge moyenne de **tous** les autres articles.
- Le conseil « retirer de la carte » n'est jamais nuancé (un produit peut être utile, comme le café d'un client qui prend aussi un plat).

**Préconisations.**
- Urgent, petit : classer par famille (ou par catégorie), et sortir la vente au poids du classement.
- Important, petit : pour chaque « gros vendeur peu rentable », proposer un prix (« à 3,800 DT au lieu de 3,500 DT, il passe à 32 % de coût matière »).

### 4.9 Analyses › Calendrier tunisien — 6,5/10

**Ce qu'il montre.** Les fêtes et vacances des 3 prochains mois, avec l'effet constaté l'an dernier et un conseil. Les 12 derniers mois, avec l'effet de chaque période.

**Décision.** Utile pour préparer le stock et l'équipe avant Ramadan ou l'Aïd. Le conseil est là.

**Détail de la note.** Aide à la décision 7, calculs 6, lisibilité 7, fraîcheur 6, rôle 7.

**Défauts trouvés.**
- **Certain.** Les jours fermés ne sont pas comptés dans la moyenne. Si le café ferme 2 jours pour l'Aïd, l'effet de l'Aïd paraît meilleur qu'il n'est.
- Ce calcul utilise encore une autre définition des ventes (partie 3).

**Préconisations.**
- Important, petit : dire « fermé 2 jours » et compter la perte de ces jours.
- Plus tard, moyen : transformer le conseil en actions : « commandez +30 % de lait et de dattes la semaine avant », « planning : renfort le soir ».

### 4.10 Analyses › Tableaux des ventes — 4,5/10

**Ce qu'il montre.** Un grand tableau des ventes par produit : jour par jour, mois par mois, ou par jour de la semaine. Export Excel.

**Décision.** Aucune. C'est un outil pour le comptable ou pour chercher un chiffre. Ce n'est pas un tableau de bord, et ce n'est pas un défaut.

**Préconisation.** Plus tard, petit : le présenter comme « Export » et non comme une analyse.

### 4.11 Bilan du mois — 6/10

**Ce qu'il montre.** Le résultat de gestion du mois, les ventes HT, la marge brute, la TVA, le chemin « des ventes au résultat », le coût des ingrédients par article (avec la règle « au-delà de 35 %, l'article rapporte peu »), la comparaison avec le mois d'avant et le même mois l'an dernier, les achats par fournisseur.

**Décision.** La règle des 35 % est un vrai conseil. La comparaison avec l'an dernier est précieuse. Mais il manque les deux chiffres qui décident le plus : **coût du personnel en %** et **prime cost**.

**Détail de la note.** Aide à la décision 6, calculs 6, lisibilité 6, fraîcheur 6, rôle 8.

**Défauts trouvés.**
- **Certain.** Pour le mois en cours, les ventes vont jusqu'à aujourd'hui, mais les salaires et les charges fixes comptent pour le mois entier. Le 5 du mois, le café paraît en grosse perte. L'écran dit « en cours », mais ne donne pas de **résultat prévu** en fin de mois.
- **Certain.** Le mois en cours est comparé au mois d'avant **entier** (pas aux mêmes jours).
- **Certain.** La TVA de cet écran ne retire pas les remises partenaires et ignore le crédit de TVA reporté. Elle diffère donc de la Déclaration de TVA.
- **À vérifier.** Si un café n'a pas de recettes ni de stock suivi, le coût des marchandises est presque nul et la marge brute proche de 100 %. Le résultat est alors très trop beau. L'écran ne prévient pas.
- Le coût des ingrédients par article utilise le prix de la carte, pas le prix réellement encaissé.

**Préconisations.**
- Urgent, petit : pour le mois en cours, afficher « Résultat prévu en fin de mois » (ventes au rythme actuel moins charges du mois), et comparer aux mêmes jours du mois d'avant.
- Urgent, petit : prévenir quand le coût des marchandises est trop bas pour être vrai (« moins de 15 % : vos recettes ou vos stocks ne sont pas complets »).
- Important, petit : ajouter coût du personnel % et prime cost, avec des repères et une phrase (« Le personnel coûte 41 % des ventes ; un café vise souvent 25 à 35 % »). Repères courants, à adapter à chaque café.
- Important, petit : reprendre la TVA de la Déclaration de TVA.

### 4.12 Espace Comptabilité (tableau d'accueil de l'espace) — 4,5/10

**Ce qu'il montre.** « Ce mois-ci, le café gagne (ou perd) X pour l'instant », « TVA à payer », ventes HT, marge brute, salaires, plus grosses dépenses, accès au comptable.

**Décision.** Aucune claire. Et la phrase principale peut tromper.

**Défauts trouvés.**
- **Certain.** « Le café perd X pour l'instant » en début de mois, à cause des salaires du mois entier (même cause que 4.11). Phrase alarmante sans raison.
- **Certain.** « TVA à payer » sans le crédit reporté : l'écran peut dire « à payer » quand la Déclaration dit « crédit à reporter ».
- Il répète le Bilan du mois.

**Préconisations.**
- Urgent, petit : utiliser le résultat prévu et la TVA de la Déclaration.
- Important, petit : le fusionner avec le Bilan du mois, ou ne garder que des raccourcis.

### 4.13 Banque et caisse — 6/10

**Ce qu'il montre.** L'argent disponible (caisse et banque), ce qu'il faut payer sous 30 jours (et le retard), les derniers mouvements, les remises partenaires à encaisser, les écarts de caisse sur 30 jours.

**Décision.** On sait quoi payer et quand (bouton « Payer »). Les écarts de caisse sont suivis, par personne. Mais la question du patron, « **pourrai-je tout payer ce mois-ci ?** », n'a pas de réponse directe.

**Détail de la note.** Aide à la décision 6, calculs 6,5, lisibilité 6, fraîcheur 6, rôle 7.

**Préconisations.**
- Important, moyen : une ligne « Dans 30 jours, il vous restera environ X » (disponible + ventes prévues − paiements prévus − salaires), en rouge sous un seuil choisi par le propriétaire.
- Plus tard, petit : alerte quand la caisse garde trop d'espèces (« déposez 1 200 DT à la banque »).

### 4.14 Déclaration de TVA — 7/10

**Ce qu'il montre.** La TVA collectée par taux, la TVA déductible, le crédit reporté, à payer ou à reporter, les dates limites, l'alerte des articles à 0 %.

**Décision.** Simple et claire : payer avant telle date, corriger le taux d'un article. Les dates restent à faire vérifier par un comptable (déjà dit dans `EVALUATION.md`).

**Défaut.** **Certain.** Une vente sans article reconnu compte à 0 % ici, mais à 19 % dans les Marges. Petit écart.

### 4.15 Anti-fuite — 7,5/10

**Ce qu'il montre.** La fuite estimée (stock et caisse) par service, jour, semaine ou mois, comparée à la période d'avant. Les 5 plus gros écarts. Une carte des jours et services. Des phrases (« Le service du soir concentre 70 % des écarts »). La fiabilité des comptages. Le détail par produit avec la tolérance.

**Décision.** C'est le meilleur écran pour agir : on sait **quel produit**, **quel service** et **quelle équipe** regarder. La note rappelle qu'un écart n'est pas une preuve. « Pas encore mesuré » quand rien n'est compté : bien.

**Défauts trouvés.**
- La tuile de l'Accueil n'a pas reçu la correction « Pas encore mesuré » (voir 4.1).
- **À vérifier.** Les montants en dinars de l'anti-fuite sont visibles par un gérant qui ne voit pas l'argent. C'est peut-être voulu (son travail), à confirmer.

**Préconisation.** Plus tard, petit : une action proposée pour chaque fuite (« recomptez le lait demain matin », « vérifiez la recette du cappuccino : 180 ml prévus »).

### 4.16 Ma journée, Résumé de la journée, Résumé du soir — 6,5/10

**Ce qu'ils montrent.** Les ventes du jour, les sorties d'argent, le solde de la journée, l'état de la caisse, les produits vendus, les dépenses, l'écart de caisse, les pertes, l'équipe du lendemain. Le Résumé du soir part en WhatsApp ou par e-mail, en derja, français ou arabe, avec une alerte si les ventes baissent de 30 % ou plus.

**Décision.** Bonne pour le contrôle du soir : caisse juste ou non, oubli de clôture. Le ticket moyen n'apparaît que si le gérant tape le nombre de couverts à la main.

**Défauts.**
- Trois écrans pour la même journée. On ne sait pas lequel ouvrir.
- **Certain.** Pas de ticket moyen automatique en mode caisse.

**Préconisation.** Important, moyen : un seul écran « Ma journée », avec le résumé à partager dedans. Ajouter la marge du jour et le ticket moyen.

### 4.17 Briefing du matin (Pastrami) — 7,5/10

**Ce qu'il montre.** 3 à 5 lignes en derja : ventes d'hier (comparées au même jour la semaine d'avant), écart de caisse anormal, caisse oubliée, stock sous le seuil, fuite d'hier, remises partenaires, dernier comptage du stock, équipe du jour, gâteaux à retirer. Avec des boutons (« Chnowa nechri ? », « A3mel comptage »).

**Décision.** Excellent format : peu de lignes, une action par ligne, un bouton. Chaque rôle ne voit que ce qui le concerne.

**Ce qui manque.** La marge d'hier, l'objectif du jour, et une ligne sur l'équipe : « 3 personnes au planning pour un mardi à 250 DT : c'est beaucoup ».

**Préconisation.** Important, petit : ajouter 1 ligne « argent » (marge d'hier, objectif du jour) et 1 ligne « équipe ».

### 4.18 Espace RH (tableau), regard rapide — 6,5/10

Paie réglée en %, reste à payer, demandes en attente, contrats qui finissent, absents, retards du mois. Les actions sont claires (payer, répondre). Il manque le **coût du personnel comparé aux ventes**, qui est la vraie décision (embaucher, réduire des heures).

---

## 5. Les indicateurs du métier : présents ou absents

| Indicateur | Où ? | État |
|---|---|---|
| Chiffre d'affaires du jour, de la semaine, du mois | Partout | Présent, mais 4 définitions différentes |
| Comparaison semaine d'avant, mois d'avant | Accueil, Analyses, Bilan | Présent |
| Comparaison avec l'an dernier | Bilan du mois, Calendrier | Présent, absent de l'Accueil et des Analyses de vente |
| Objectif du jour, du mois | Accueil, Analyses | Présent, deux calculs différents |
| Ticket moyen, nombre de clients | Ma journée | Seulement si saisi à la main |
| Chiffre par heure | Accueil (courbe du jour, mode caisse) | En partie : pas de moyenne par heure sur plusieurs semaines |
| Coût matière % | Bilan du mois | Présent, fiable seulement avec recettes et stock |
| Marge par produit | Marges, Classement | Présent, calculs à corriger |
| Coût du personnel % | Nulle part | **Absent** |
| Prime cost | Nulle part | **Absent** |
| Seuil de rentabilité | Marges | En marge par jour, faux en milieu de mois ; absent en chiffre d'affaires |
| Écarts de stock | Anti-fuite | Présent, bon |
| Prévision des ventes | Analyses (fin de mois) | Présent, sous-estimée pendant la journée |
| Prévision de trésorerie | Nulle part | **Absent** |
| Alertes | Accueil, Briefing, Résumé du soir | Bien pour le stock, les tâches et la baisse des ventes ; rien sur la marge ni le personnel |

---

## 6. Ce qu'il faudrait ajouter pour que les écrans disent quoi faire

Les écrans montrent beaucoup. Pour décider, il faut passer de « voici les chiffres » à « voici quoi faire, et ce que ça rapporte ». Exemples de messages que l'application peut calculer avec ce qu'elle a déjà :

1. **Changer un prix** : « Le coût du cappuccino est passé de 28 % à 36 % (lait plus cher). À 3,800 DT, il revient à 31 %. » (recette + coût moyen des produits)
2. **Retirer un plat** : « Le tajine : 9 ventes en 90 jours, marge 2 DT. Il occupe la cuisine et le stock. À retirer ou à proposer en plat du jour. » (Classement de la carte, par famille)
3. **Commander moins** : « Vous avez jeté 4 kg de croissants ce mois-ci (pertes déclarées). Commandez 10 % de moins le lundi. » (pertes + jour de la semaine)
4. **Ajuster l'équipe** : « Mardi matin : 180 DT de ventes pour 2 serveurs (8 heures payées). Le samedi soir : 900 DT pour 2 serveurs. Déplacez une personne. » (planning + ventes par heure)
5. **Réduire une charge** : « L'électricité a monté de 35 % par rapport au même mois l'an dernier. » (charges par catégorie, comparées à N-1)
6. **Seuil** : « Il faut vendre 520 DT par jour pour payer les charges. Vous êtes à 480 DT en moyenne ce mois. »

Pour chaque message : une phrase, un chiffre de gain, un bouton qui ouvre le bon écran (prix de l'article, bon de commande, planning, dépenses).

---

## 7. Ce qu'il faudrait supprimer ou fusionner

| Doublon | Où | Proposition |
|---|---|---|
| Le résultat du mois, calculé 3 fois, avec 2 méthodes | Bilan du mois, Espace Comptabilité, Analyses › Marges (« Le mois ») | **Un seul « Bilan du mois »** avec la marge par famille et par produit. Le tableau de l'espace Comptabilité devient une liste de raccourcis. |
| Marge par article, 3 fois | Bilan du mois (ingrédients par article), Marges (par produit), Classement de la carte | **Une seule page « Marge par plat »**, avec le classement. |
| Objectif du mois, 2 fois | Vue d'ensemble (« Pour décider ») et Comparer et agir | Le garder dans « Pour décider ». |
| « Vos jours forts », meilleurs articles, ventes par catégorie | Accueil et Vue d'ensemble des Analyses ; catégories aussi dans Comparer et Types | Accueil : 7 derniers jours. Analyses : le mois. Retirer les autres. |
| Moyenne par jour de la semaine, 3 fois | Vue d'ensemble, « Jour à renforcer », Comparer et agir | Une seule fois, dans « Jour à renforcer ». |
| Une journée, 3 écrans | Ma journée, Résumé de la journée, carte Résumé du soir | Un seul « Ma journée ». |
| 9 onglets dans Analyses | Analyses | **4 onglets** : « Pour décider », « Produits et marges », « Comparer », « Saisons et calendrier ». « Tableaux des ventes » devient un bouton « Exporter ». |

Rangement du menu :
- Les Analyses sont dans « Achats et stock ». Elles iraient mieux dans leur propre rubrique ou dans « Finances ».
- « Marges » et « Classement de la carte » ne sont **pas dans le menu** : on ne les trouve qu'en ouvrant les Analyses. C'est pourtant ce que le propriétaire demande le plus.

---

## 8. Note globale et 5 actions prioritaires

**Note globale : 6/10.** Les tâches du jour sont bien guidées. L'argent ne l'est pas encore : on voit les ventes, pas assez ce qu'on gagne, et les chiffres ne concordent pas d'un écran à l'autre.

Les 5 actions qui apporteraient le plus :

1. **Un seul chiffre d'affaires partout** (ventes validées, remises retirées, TTC et HT), et un seul objectif du jour. Effort : moyen. Sans cela, toute décision est fragile.
2. **Des marges justes** : produits sans recette hors des totaux (avec la part des ventes concernées en haut), charges réparties sur les jours d'ouverture prévus, remises retirées, Classement de la carte par famille et sans la vente au poids. Effort : petit à moyen.
3. **Un mois en cours honnête** : « résultat prévu en fin de mois », comparaison sur les mêmes jours, TVA reprise de la Déclaration (Bilan et espace Comptabilité). Effort : petit.
4. **Les indicateurs qui manquent** : coût du personnel %, prime cost, seuil de rentabilité en ventes par jour, ticket moyen automatique en mode caisse, ventes par heure en moyenne. Avec des repères colorés. Effort : moyen.
5. **Une carte « Que faire cette semaine »** en haut de l'Accueil et dans le Briefing : 3 décisions chiffrées au plus (prix, plat, commande, équipe, charge), chacune avec son gain et un bouton. Effort : moyen, après les actions 1 et 2.

À faire tout de suite, très petit effort : la tuile Anti-fuite de l'Accueil (« Pas encore mesuré »), l'historique de l'Accueil pour le gérant sans l'argent, et le texte « arrondie au-dessus ».

---

## Annexe technique (fichier:ligne)

Chemins depuis la racine du dépôt.

**Définitions différentes du chiffre d'affaires (certain)**
- `backend/src/Service/Stats/DashboardStats.php:24,37` : Accueil, `total_collected - partner_discount`, statut validé seulement.
- `backend/src/Service/Analytics/SalesAnalytics.php:34-36` : somme de `l.amount` (lignes sans montant = 0), statut `!= reading` (donc à vérifier compris), remises partenaires non retirées. Idem `SalesReport.php` (`totals`, requête `c.status != :reading`) et `SalesSeasons.php:40`.
- `backend/src/Service/Analytics/TunisianCalendar.php:161` : `SUM(total_collected)`, remises non retirées.
- `backend/src/Service/Analytics/ProfitReport.php:34` : lignes TTC, remises non retirées.
- Objectif du jour : `mobile/lib/screens/dashboard_screen.dart` (`_goal`, données validées) contre `SalesAnalytics.php:246-247` (données à vérifier comprises).

**Accueil**
- `mobile/lib/screens/dashboard_screen.dart:58` demande 63 jours ; `backend/src/Controller/Api/DashboardController.php:33` refuse plus de 30 jours au gérant sans l'argent ; l'erreur est avalée par `soft()` (`dashboard_screen.dart:66`).
- `mobile/lib/screens/dashboard_screen.dart:1306` : `total <= 0` affiche « Aucune fuite » sans lire `hero['stockMeasured']` (`backend/src/Controller/Api/LeakController.php:61`). L'écran Anti-fuite le lit : `leak_screen.dart:239`.
- Ticket moyen : `CashClosure::setCovers` n'est appelé que dans `backend/src/Controller/Api/ClosureController.php:248` ; `backend/src/Service/Register/RegisterSales.php` ne le remplit jamais.

**Analyses**
- Journée en cours comptée entière : `SalesAnalytics.php:60` (mêmes jours du mois d'avant, jour courant inclus), `:104` (projection), `:172` (tendance) ; `SalesReport.php` levier « month » (`$elapsed = jour du mois`).
- Objectif du mois = mois précédent + 5 % : `SalesReport.php` (`MONTH_GROWTH = 5`).
- Panier × 30 jours : `SalesReport.php:218,221` ; jour faible × 4 : `SalesReport.php:199-200`.
- Texte « arrondie au-dessus » : `mobile/lib/screens/analytics_screen.dart:284` ; calcul `round()` : `SalesAnalytics.php:230`.
- Vente au poids en grammes : `backend/src/Service/Register/RegisterSales.php:260` ; reprise sans correction dans `MenuMatrix.php:43` et `SalesAnalytics.php` (quantités, objectifs).

**Marges**
- Sans recette = coût 0 dans les totaux : `backend/src/Service/Analytics/ProfitReport.php:36-38,48-51,73` ; avertissement en bas : `mobile/lib/screens/profit_view.dart:195`.
- Charges du mois ÷ jours déjà vendus : `ProfitReport.php:77-78,80,97`.
- Coût de recette au coût moyen actuel : `backend/src/Service/Accounting/AccountingReport.php` (`recipeCost`, vers la ligne 313).
- TVA par défaut 19 % sans article : `ProfitReport.php:33` ; 0 % dans `VatReturn.php` (`closureByRate`).
- Classement de la carte, toutes familles mélangées : `backend/src/Service/Analytics/MenuMatrix.php:63-70`.

**Bilan du mois et Comptabilité**
- Mois en cours : `backend/src/Service/Accounting/Period.php` (`month()` va jusqu'au dernier jour du mois) ; salaires du mois entier : `AccountingReport.php` (`salaries()`) ; comparaison au mois d'avant entier : `backend/src/Controller/Api/AccountingController.php:251`.
- TVA du Bilan sans remises ni crédit reporté : `AccountingReport.php:146` (`vat()`), à comparer à `backend/src/Service/Accounting/VatReturn.php` (`closureByRate`, `carriedCredit`). Affichée dans `mobile/lib/screens/management_screen.dart` et `mobile/lib/screens/space_dashboards.dart:273`.
- Phrase « le café perd … pour l'instant » : `mobile/lib/screens/space_dashboards.dart:272`.
- Coût des marchandises fondé seulement sur les sorties de stock : `AccountingReport.php` (`costOfGoodsSold`). À vérifier pour un café sans recettes ni stock.

**Menu**
- Analyses rangées dans « Achats et stock », sans « Marges » ni « Classement de la carte » : `mobile/lib/screens/home_shell.dart:912-916`.
