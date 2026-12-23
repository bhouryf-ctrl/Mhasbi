# Audit d'ergonomie de Mhasbi, vu par l'administratif

*Audit fait le 23 décembre 2026 sur la version web locale (compte de démonstration « Café Démo », propriétaire Fares), sur ordinateur (1440 × 1000) et sur téléphone (390 × 844). Aucun fichier de l'application n'a été modifié.*

*Les captures citées sont dans `/tmp/claude-0/s/092090534662/scratchpad/audit/`. Ce dossier est temporaire : copiez-les ailleurs si vous voulez les garder.*

---

## 1. Résumé

**Ce qui marche bien.** L'appli parle simplement (« Actif : ce que le café possède », « le café gagne de l'argent »). Les écrans Banque et caisse, Factures et papiers et Vérifier la facture sont clairs : la photo est à côté du formulaire, et les champs mal lus sont surlignés. La paie en 5 étapes guide bien. Le calcul du « vrai coût » d'une augmentation est excellent. Les alertes de fin de contrat sont visibles partout.

**Les 5 problèmes les plus gênants :**

1. **Deux résultats opposés pour le même mois.** Pour décembre 2026, « Bilan du mois » affiche une **perte de −705,879 DT**, alors que « Comptabilité », en vue Mois, affiche un **bénéfice de +2 399,780 DT**. L'administratif ne sait plus lequel croire.
2. **Trois montants différents pour le même salaire.** Pour Youssef, la fiche dit 1 000 DT net, « Lancer la paie » dit 796,593 DT et le bulletin dit 1 000 DT. Le total des « Salaires du mois » (3 128 DT) ne correspond ni au « Net à payer » des bulletins (3 440 DT), ni au coût employeur (4 918 DT). Aucun écran n'explique ces écarts.
3. **La paie n'est pas clôturée depuis 11 mois, mais on ne le voit qu'en Comptabilité.** Ni l'accueil ni le tableau de bord RH n'en parlent. Les déclarations CNSS et impôts sont cachées en bas de « Salariés et contrats », sans date limite.
4. **La recherche (Ctrl+K) envoie au mauvais endroit.** « Dépenses » ouvre Ma journée, « paie » ouvre Banque et caisse, « Demandes » ouvre Réservations. « TVA », « CNSS » et « comptable » ne trouvent rien.
5. **La partie finances est dispersée.** Elle est tout en bas du menu Service, sous « Carte et salle ». Il existe deux boutons différents pour préparer le dossier du comptable. Le pointage est dans l'espace Service alors que les retards sont dans l'espace RH. Et certains chiffres se contredisent d'un écran à l'autre (retards, demandes).

---

## 2. Le parcours « fin de mois », étape par étape

| # | Tâche | Où on va aujourd'hui | Clics (environ) | Points de friction |
|---|---|---|---|---|
| 1 | Vérifier les factures reçues | Factures et papiers → filtre « À vérifier » → la facture | 3 | Le bouton **Valider** est tout en bas d'un long formulaire (il faut descendre après toutes les lignes). Aucun total « lu sur la facture / saisi » n'est visible pendant la saisie. |
| 2 | Payer les fournisseurs | Banque et caisse → « À payer dans les 30 jours » → Payer | 2 par facture | Ça marche bien. Il manque seulement un bouton « tout payer » ou un regroupement par fournisseur. |
| 3 | Noter les dépenses (loyer, STEG…) | Dépenses → Ajouter | 2 | On ne sait pas s'il faut passer par « Recevoir une facture → Frais généraux » ou par « Dépenses → Ajouter ». Les deux existent, et la facture STEG apparaît dans les deux. Le bouton « Ajouter » et la tuile « Ajouter une dépense » font la même chose. |
| 4 | Traiter les demandes (congés, avances) | Espace RH → Demandes | 2 | Le badge rouge « 1 » invite à agir, mais la page affiche « À décider (0) » : la demande attend l'avis du gérant. Le propriétaire ne voit pas comment décider sans attendre. |
| 5 | Corriger le pointage | **Espace Service** → Retards et heures en plus | 3 (changer d'espace) | Ce n'est pas dans l'espace RH. Le tableau de bord RH affiche « 2 retard(s) » pour trois salariés, alors que cette page affiche « Retards : 0 ». Il reste 6 oublis de pointage à corriger. |
| 6 | Lancer la paie | Espace RH → Lancer la paie → Calculer → Contrôler → Valider (mot de passe) → Clôturer | 6 à 8 | Les étapes sont claires. En revanche, les montants « Salaire » de ce tableau ne sont pas ceux des bulletins (voir problème 2). L'étape « Clôturer » ne dit pas que les 11 mois précédents ne sont pas clôturés. |
| 7 | Payer les salaires | Lancer la paie → toucher un salarié → versement | 2 par salarié | On paie le « reste à payer » calculé à la date du jour, pas le net du bulletin. C'est source d'erreur. |
| 8 | Sortir les déclarations CNSS et impôts | Salariés et contrats → **descendre tout en bas** → tuile « Déclarations pour le comptable » | 3 + défilement | Cette page n'est ni dans le menu ni dans la recherche. Elle n'indique aucune date limite. Elle affiche « Provisoire » pour tous les mois. |
| 9 | Regarder le résultat du mois | Bilan du mois | 1 (après défilement du menu) | Ce résultat n'est pas celui de la Comptabilité (voir problème 1). La note en bas dit « ne remplacent pas la comptabilité officielle », alors qu'une page Comptabilité existe juste en dessous dans le menu. |
| 10 | Envoyer au comptable | Comptabilité → Envoyer au comptable **ou** Bilan du mois → Exporter → Exporter le mois (ZIP) | 2 | Il y a deux dossiers différents. On ne choisit pas le destinataire : le fichier part dans les téléchargements, sans adresse du comptable enregistrée. Rien ne vérifie avant l'envoi que le mois est prêt (factures à vérifier, paie non clôturée). |

**Bilan du parcours :** une quarantaine de clics, **trois changements d'espace** (Service → RH → Service → RH) et **au moins deux endroits** où l'administratif doit deviner le bon chiffre. Il manque une page qui dise « voici ce qu'il reste à faire pour boucler décembre ».

---

## 3. Constats écran par écran

### 3.1 Accueil et tableau de bord (espace Service)
Capture : `02-accueil-service.png`

- **Ce qui gêne :** l'accueil est fait pour le service en salle (ventes du jour, objectif, « Passation »). Le bloc « À faire maintenant » montre les contrats et les paiements en retard, mais **pas** la paie non clôturée, les déclarations CNSS et impôts, le n° CNSS manquant pour 4 salariés, ni la TVA du mois.
  **Préconisation :** ajouter ces rappels à « À faire maintenant », chacun avec sa date limite et un bouton direct.
  **Priorité : Urgent.**
- **Ce qui gêne :** la bulle de l'assistant Pastrami s'ouvre en dialecte tunisien écrit en lettres latines (« Ahla ! Ana Pastrami… », boutons « Ba3d » / « Yalla »), alors que toute l'appli est en français. Elle recouvre une partie de l'écran.
  **Préconisation :** la bulle suit la langue choisie pour l'appli. Elle ne s'ouvre qu'une fois, puis reste réduite.
  **Priorité : Important.**

### 3.2 Menu latéral, espaces et recherche
Captures : `02-accueil-service.png`, `17-recherche-depenses.png`, `30-rh-accueil.png`, `60-config.png`

- **Ce qui gêne :** dans l'espace Service, le groupe **Finances** (Bilan du mois, Comptabilité, Dépenses, Banque et caisse, Factures et papiers) est le dernier du menu. Sur un écran d'ordinateur, il faut faire défiler le menu pour le voir. Pour l'administratif, c'est pourtant le cœur du travail.
  **Préconisation :** créer un espace « Gestion » (ou « Argent ») dans la barre des espaces, avec dans l'ordre : Factures et papiers, Dépenses, Banque et caisse, Bilan du mois, Comptabilité, Déclarations. À défaut, monter le groupe Finances en premier pour le propriétaire.
  **Priorité : Important.**
- **Ce qui gêne :** la recherche ne classe pas les résultats et n'a pas de synonymes.
  - « Dépenses » met Ma journée en premier, car son sous-titre contient le mot « dépenses ». Entrée ouvre donc la mauvaise page.
  - « paie » donne d'abord « Banque et caisse » (le mot « paiements »).
  - « Demandes » ouvre Réservations (« demandes en ligne »).
  - « TVA », « CNSS », « IRPP », « comptable », « déclaration », « salaire » ne trouvent rien ou presque.

  **Préconisation :** mettre d'abord les pages dont le **titre** contient le mot cherché, ajouter des mots-clés par page (TVA → Bilan du mois ; CNSS, IRPP, déclaration → Déclarations ; comptable → Comptabilité ; salaire → Lancer la paie) et ajouter les pages cachées (Déclarations, Informations employeur, Barème, Augmentations prévues).
  **Priorité : Urgent** (petit effort, gros gain).
- **Ce qui gêne :** le pointage et les retards sont dans l'espace Service. Quand on les ouvre depuis l'espace RH, on est renvoyé dans l'espace Service.
  **Préconisation :** les mettre aussi dans l'espace RH, dans le groupe « Gestion du personnel », pour le propriétaire.
  **Priorité : Important.**

### 3.3 Factures et papiers, réception et vérification d'une facture
Captures : `10-factures.png`, `11-recevoir-facture.png`, `51-facture-verif.png`

- **Ce qui marche :** les compteurs (À vérifier, À payer, En retard, Écarts de caisse), les filtres et l'encart « À vérifier en premier ». La vérification met la photo à côté du formulaire et liste « 4 points à vérifier ».
- **Ce qui gêne :** le bouton « Valider et entrer en stock » est tout en bas, après toutes les lignes. On ne voit pas en permanence le total HT, la TVA et le net saisis, face au « Net à payer » lu sur la facture.
  **Préconisation :** une barre fixe en bas de l'écran avec « Total saisi 133,090 DT / lu 133,090 DT ✓ », puis Enregistrer le brouillon et Valider.
  **Priorité : Important.**
- **Ce qui gêne :** le même geste porte plusieurs noms : « Clôture de caisse » (bouton ici), « Fermer la caisse » (menu) et « Clôtures » (onglet). La page « Recevoir une facture » a aussi un en-tête différent des autres pages (petit titre dans la barre du haut).
  **Préconisation :** choisir un seul mot (« Fermer la caisse ») partout.
  **Priorité : Confort.**

### 3.4 Fournisseurs et commandes fournisseurs
Capture : `12-fournisseurs.png`

- **Ce qui gêne :** la recherche « Fournisseurs » a ouvert « Commandes fournisseurs ». La page Fournisseurs elle-même (contacts, solde dû par fournisseur) est difficile à atteindre par la recherche.
  **Préconisation :** voir le classement de la recherche (3.2). Sur la fiche fournisseur, afficher « vous lui devez X DT » avec un bouton Payer.
  **Priorité : Confort.**

### 3.5 Dépenses
Capture : `13-depenses-vraie.png`

- **Ce qui gêne :** la page fait double emploi avec « Recevoir une facture → Frais généraux » (la facture STEG apparaît dans les deux). Le bouton « + Ajouter » et la tuile « Ajouter une dépense » font la même chose. Les avances sur salaire y figurent en « Salaires », ce qui surprend.
  **Préconisation :** une phrase d'aide en haut : « Vous avez une facture ? → Factures et papiers. Paiement sans facture (avance, petit achat) → ici. » Supprimer le doublon du bouton.
  **Priorité : Important.**

### 3.6 Banque et caisse
Capture : `14-banque.png`

- **Ce qui marche :** c'est l'écran le plus utile pour l'administratif. On y voit le disponible, l'argent à payer sous 30 jours et un bouton **Payer** sur chaque ligne.
- **Ce qui gêne :** les salaires à verser (2 978 DT) n'apparaissent pas dans « À payer dans les 30 jours ». Seules les factures y sont.
  **Préconisation :** ajouter une ligne « Salaires de décembre : 2 978,097 DT, à verser avant le … » avec un lien vers Lancer la paie, ainsi que la CNSS et les impôts à reverser.
  **Priorité : Important.**

### 3.7 Bilan du mois
Captures : `15-bilan-mois.png`, `15b-bilan-mois-bas.png`, `15c-bilan-exporter.png`

- **Ce qui gêne :** le résultat de décembre est de **−705,879 DT**, alors que la Comptabilité affiche **+2 399,780 DT** pour le même mois (`18-compta-mois.png`). Deux raisons :
  - le Bilan compte les salaires « pas encore versés », mais seulement le salaire calculé à ce jour, sans les charges patronales ;
  - la Comptabilité ne compte que les salaires déjà versés (150 DT), et les achats au lieu des marchandises réellement utilisées.

  **Préconisation :** utiliser le même calcul dans les deux pages, ou nommer clairement les deux chiffres (« Résultat estimé du mois » / « Résultat comptable »), avec une ligne « Pourquoi c'est différent : salaires non clôturés 2 978 DT, stock … ».
  **Priorité : Urgent.**
- **Ce qui gêne :** la ligne « Salaires 3 128,097 DT » ne correspond pas au coût réel pour le café (coût employeur des bulletins : 4 918,222 DT).
  **Préconisation :** prendre le coût employeur des bulletins (brut et charges patronales).
  **Priorité : Urgent.**
- **Ce qui gêne :** « Exporter → Exporter le mois (ZIP) » fait concurrence au bouton « Envoyer au comptable » de la Comptabilité, et la note du bas dit « ne remplacent pas la comptabilité officielle ».
  **Préconisation :** garder un seul envoi au comptable (dans Comptabilité) et mettre ici un lien « Voir la comptabilité du mois ».
  **Priorité : Important.**

### 3.8 Comptabilité (résultat et bilan, balance, journal, grand livre, envoi)
Captures : `16-compta.png`, `16b-compta-bas.png`, `18-compta-mois.png`, `19-balance.png`, `20-grand-livre.png`, `21-journal.png`, `71-tel-compta.png`

- **Ce qui marche :** les mots sont simples (« Actif : ce que le café possède ou doit recevoir »). Un clic sur un compte ouvre son grand livre. Le contrôle « Total des débits = total des crédits » est présent.
- **Ce qui gêne :** la bannière jaune énumère « 01/2026, 02/2026, … 11/2026 » sur deux lignes (sept lignes sur téléphone). Il n'y a pas de bouton pour agir.
  **Préconisation :** « 11 mois de paie ne sont pas clôturés : les salaires sont incomplets », suivi d'un bouton « Clôturer la paie ».
  **Priorité : Urgent.**
- **Ce qui gêne :** en vue Mois (décembre, mois en cours), la bannière disparaît alors que la paie de décembre n'est pas clôturée non plus. Le « bénéfice » de 2 399 DT paraît sûr alors qu'il manque environ 3 000 DT de salaires.
  **Préconisation :** afficher la même alerte pour le mois en cours.
  **Priorité : Urgent.**
- **Ce qui gêne :** le journal des écritures n'a pas d'en-têtes « Débit / Crédit » : les montants sont dans deux colonnes sans titre. Le grand livre affiche « solde −1 280,145 DT » pour le compte 401, alors que la balance dit « 1 280,145 DT solde créditeur ». Pour un non-comptable, le signe moins fait peur.
  **Préconisation :** des titres de colonnes « Débit » et « Crédit », et la même façon d'écrire le solde partout (« 1 280,145 DT dû aux fournisseurs »).
  **Priorité : Important.**
- **Ce qui gêne :** il n'y a pas d'export du grand livre d'un seul compte.
  **Préconisation :** un bouton Imprimer / Excel dans la fenêtre du grand livre.
  **Priorité : Confort.**
- **Ce qui gêne (à faire vérifier par un comptable) :** le bilan n'a pas de ligne « Stock », alors que le Bilan du mois parle d'un inventaire de 230,969 DT. Les avances sur salaire sont passées directement en charge 640, et non en compte d'avances au personnel.
  **Préconisation :** faire relire le plan de comptes par un expert-comptable avant d'annoncer « remplacer le comptable ».
  **Priorité : Important.**
- **Ce qui gêne :** « Envoyer au comptable » télécharge un fichier ZIP sans demander à qui l'envoyer et sans vérifier que le mois est prêt.
  **Préconisation :** enregistrer l'e-mail du comptable dans Réglages. Afficher avant l'envoi une liste de contrôle : factures à vérifier 1, paie non clôturée, oublis de pointage 6, n° CNSS manquants 4. Ensuite seulement, « Envoyer par e-mail » ou « Télécharger ».
  **Priorité : Important.**
- **Ce qui gêne :** la bascule Année / Mois touche le sous-titre. Sur téléphone, elle touche le bouton Envoyer.
  **Priorité : Confort.**

### 3.9 Tableau de bord RH
Captures : `30-rh-accueil.png`, `30b-rh-accueil-bas.png`

- **Ce qui marche :** une phrase de synthèse claire (« 1 demande en cours… 2 contrats finissent… Reste à payer 2 978 DT ») et des raccourcis.
- **Ce qui gêne :** « Retards du mois » affiche 2 retards pour Amira, Sami et Youssef, alors que la page « Retards et heures en plus » affiche **0 retard** et 6 oublis (`45-retards.png`).
  **Préconisation :** une seule source pour ces chiffres, et des libellés identiques.
  **Priorité : Urgent.**
- **Ce qui gêne :** rien n'y dit que la paie n'est pas clôturée depuis janvier ni que les déclarations sont à faire.
  **Priorité : Urgent** (même correction qu'en 3.1).
- **Ce qui gêne :** le graphique « Paie du mois par salarié » n'affiche les montants qu'au survol de la souris, ce qui ne marche pas sur téléphone.
  **Préconisation :** écrire le montant sous chaque barre.
  **Priorité : Confort.**

### 3.10 Salariés et contrats
Captures : `31-salaries.png`, `31c-salaries-bas.png`

- **Ce qui gêne :** la **liste des salariés est tout en bas**, sous 6 alertes et 6 tuiles. Les alertes de fin de contrat sont affichées **deux fois** (dans « À surveiller » et en bandeaux jaunes). L'alerte « N° CNSS manquant » est répétée 4 fois, une par salarié.
  **Préconisation :** mettre la liste des salariés en haut. Regrouper les alertes (« 4 salariés sans n° CNSS → compléter ») et retirer les doublons.
  **Priorité : Important.**
- **Ce qui gêne :** la carte de chaque salarié indique « Demandes à traiter 0 », alors que le tableau de bord RH dit « 1 demande en attente ».
  **Priorité : Urgent** (chiffres contradictoires).
- **Ce qui gêne :** les tuiles « Déclarations pour le comptable », « Informations employeur » et « Barème de la convention » ne sont accessibles qu'ici, en bas de page.
  **Préconisation :** les mettre dans le menu (groupe Paie) et dans la recherche.
  **Priorité : Urgent** pour les Déclarations.
- **Ce qui gêne :** la carte de Sami affiche « Salaire 871,155 DT », alors que sa fiche dit « Salaire convenu 900,000 DT net ».
  **Préconisation :** écrire « gagné à ce jour : 871,155 DT (sur 900,000) ».
  **Priorité : Important.**

### 3.11 Dossier d'un salarié (fiche, contrats, bulletins, congés, augmentation)
Captures : `32-dossier-salarie.png`, `32b-dossier-bas.png`, `53-dossier-bulletins.png`, `55b-augmentation-cout.png`

- **Ce qui marche très bien :** la fenêtre « Prévoir une augmentation » montre ce que l'augmentation coûte vraiment (+171,584 DT par mois, 2 059 DT par an) ligne par ligne. C'est exactement ce qu'il faut à un patron.
- **Ce qui gêne :** il y a **quatre** boutons pour modifier (« Modifier ses informations », « Modifier », « Modifier le contrat, les primes et les dates de suivi », « Renseigner »). On ne sait pas lequel choisir.
  **Préconisation :** un seul bouton « Modifier » par bloc.
  **Priorité : Important.**
- **Ce qui gêne :** « Catégorie 3 » et le « 3 » du sous-titre (« Serveur · 3 · CDD ») ne sont pas expliqués.
  **Préconisation :** « Catégorie 3 de la convention (serveur confirmé) » ou une infobulle.
  **Priorité : Confort.**
- **Ce qui gêne :** Youssef est en CDI avec « Contrats (0) », et aucune alerte ne le signale.
  **Préconisation :** une alerte « Aucun contrat enregistré ».
  **Priorité : Important.**
- **Ce qui gêne :** les 12 cartes de bulletins affichent « net à payer » sans dire si le mois a été payé et clôturé (seul novembre a « Payé »).
  **Préconisation :** une étiquette sur chaque carte : Payé / Non payé / Clôturé / Provisoire.
  **Priorité : Important.**

### 3.12 Demandes
Capture : `52-demandes.png`

- **Ce qui gêne :** la page s'appelle « Demandes à valider » (le menu dit « Demandes »). La demande de congé d'Amira est bloquée « en attente de l'avis du gérant ». Le propriétaire a un badge rouge, mais rien à décider à l'écran.
  **Préconisation :** un bouton visible « Décider sans attendre l'avis » pour le propriétaire. Ne montrer le badge que lorsqu'une action est possible.
  **Priorité : Important.**

### 3.13 Planning, pointage, retards
Captures : `43-planning.png`, `44-pointage.png`, `45-retards.png`

- **Ce qui gêne :** le planning de la semaine est vide, alors que la page des retards compte 17 services par personne en décembre. La page Pointage dit « Personne n'est prévu au planning ce jour-là ». Les 6 « oublis de pointage » ne sont pas signalés avant la paie.
  **Préconisation :** dans l'étape « Contrôler » de la paie, ajouter « 6 oublis de pointage à corriger » avec un lien.
  **Priorité : Important.**

### 3.14 Paie (Lancer la paie, Bulletins de paie, Déclarations)
Captures : `40-paie.png`, `40b-paie-bas.png`, `41-bulletins.png`, `33-declarations.png`, `33b-declarations-bas.png`, `73-tel-paie.png`

- **Ce qui marche :** la campagne en 5 étapes (Préparer, Calculer, Contrôler, Valider, Clôturer et déclarer), la validation par mot de passe et l'écriture comptable de paie avec colonnes Débit/Crédit.
- **Ce qui gêne :** « Lancer la paie » affiche **Salaires du mois 3 128,097 DT** (Youssef 796,593 DT), alors que « Bulletins de paie » affiche **Net à payer 3 439,923 DT** (Youssef 1 000 DT), pour le même mois. Le premier est le salaire gagné à la date du jour, le second le bulletin du mois entier. Rien ne le dit.
  **Préconisation :** renommer la colonne « Gagné au 23 déc. » et ajouter une colonne « Net du bulletin ». Ou, mieux : afficher le net du bulletin partout, et le « gagné à ce jour » seulement pour les avances.
  **Priorité : Urgent.**
- **Ce qui gêne :** les mois de janvier à novembre ne sont pas clôturés, mais l'écran de décembre n'en dit rien.
  **Préconisation :** « Attention : 11 mois précédents non clôturés », avec un lien vers le plus ancien.
  **Priorité : Urgent.**
- **Ce qui gêne :** la page Déclarations (CNSS trimestrielle, impôts retenus mois par mois) n'indique **aucune date limite** et tout est marqué « provisoire ». La TVA du mois (646,908 DT à payer) n'est que dans le Bilan du mois.
  **Préconisation :** un « calendrier des déclarations » (CNSS du trimestre, retenues à la source, TVA) avec date limite, montant, état (à faire / fait) et rappel sur l'accueil.
  **Priorité : Important** (effort plus gros).
- **Ce qui gêne :** sur téléphone, les 5 étapes s'empilent et il faut beaucoup faire défiler.
  **Préconisation :** n'ouvrir que l'étape en cours et réduire les autres.
  **Priorité : Confort.**

### 3.15 Réglages, comptes et accès, abonnement (espace Configuration)
Captures : `60-config.png`, `62-reglages.png`, `63-abonnement.png`

- **Ce qui gêne :** les Réglages n'ont aucune rubrique « Comptabilité » : e-mail du comptable, matricule fiscal, début de l'exercice, régime de TVA. Les « Informations employeur » sont rangées dans les RH.
  **Préconisation :** une rubrique « Mon comptable et mes déclarations » dans Réglages.
  **Priorité : Important.**
- **Ce qui gêne :** la vue d'ensemble affiche « Mode de vente : Pas encore choisi », alors que le café utilise la caisse et les commandes à table.
  **Priorité : Confort.**
- **Ce qui gêne :** le bandeau « notifications bloquées » est répété sur plusieurs pages.
  **Priorité : Confort.**

### 3.16 Version téléphone
Capture : `tel-planche.png` (8 écrans : accueil, comptabilité ×2, bilan du mois, paie ×2, bulletins, factures)

- **Ce qui gêne :** la bulle ronde de Pastrami, en bas à droite, **cache des montants** (« 45,00… », « −1 789,4… », la colonne des montants des factures).
  **Préconisation :** la placer au-dessus de la barre du bas sans chevaucher le contenu, ou permettre de la masquer.
  **Priorité : Important.**
- **Ce qui gêne :** en Comptabilité, les trois cartes (Produits, Charges, Bénéfice) sont à moitié de largeur et empilées de travers. Le bénéfice se retrouve sous l'état de résultat après défilement.
  **Priorité : Confort.**
- **Ce qui marche :** la barre du bas (Service / RH / Résas / Config) est claire, et les tableaux passent bien en liste.

### 3.17 Cohérence visuelle et lisibilité
- **Trois styles d'en-tête** coexistent :
  - un grand titre sans barre (Factures, Bilan du mois, Planning) ;
  - une flèche de retour et un grand titre (Comptabilité, Banque, Salariés) ;
  - un petit titre dans la barre du haut **et** un grand titre répété (Lancer la paie, Bulletins, Retards, Demandes à valider, Recevoir une facture).

  **Priorité : Confort.**
- Le texte secondaire (sous-lignes des montants, dates, « compte 706 ») est en gris, en 13 px, sur fond beige. Il est lisible mais petit pour un utilisateur de plus de 50 ans.
  **Préconisation :** passer à 14 px et proposer « Texte plus grand » dans Réglages.
  **Priorité : Confort.**
- Les montants sont bien alignés à droite, avec 3 décimales et une espace pour les milliers : c'est bien.

---

## 4. Liste des préconisations triées par priorité

Effort : **petit** (moins d'un jour), **moyen** (2 à 5 jours), **gros** (plus d'une semaine).

### Urgent

| # | Préconisation | Effort | Écran / fichier |
|---|---|---|---|
| U1 | Un seul résultat du mois : même calcul dans Bilan du mois et Comptabilité, ou deux noms clairs (« estimé » / « comptable ») avec l'explication de l'écart | moyen à gros | `mobile/lib/screens/management_screen.dart`, `mobile/lib/screens/accounting_screen.dart`, `backend/src/Service/Accounting/GeneralLedger.php`, `backend/src/Service/Accounting/AccountingReport.php` |
| U2 | Dans Bilan du mois, compter les salaires au coût employeur des bulletins (et pas le salaire gagné à ce jour) | moyen | `mobile/lib/screens/management_screen.dart`, calcul serveur du bilan mensuel |
| U3 | Clarifier les montants de paie : colonne « Gagné au JJ/MM » et colonne « Net du bulletin » dans Lancer la paie, même chiffre sur la carte salarié | petit à moyen | `mobile/lib/screens/payroll_screen.dart`, `mobile/lib/screens/hr_screen.dart`, `backend/src/Service/Payroll/SalaryPayments.php` |
| U4 | Alerte « paie non clôturée » et « déclarations à faire » sur l'accueil, le tableau de bord RH et Lancer la paie, avec bouton direct ; bannière courte (« 11 mois… ») en Comptabilité, aussi pour le mois en cours | petit à moyen | `mobile/lib/screens/dashboard_screen.dart`, `mobile/lib/screens/space_dashboards.dart`, `mobile/lib/screens/payroll_campaign.dart`, `mobile/lib/screens/accounting_screen.dart` |
| U5 | Recherche : titre d'abord, mots-clés (TVA, CNSS, IRPP, déclaration, comptable, salaire), pages cachées ajoutées | petit | `mobile/lib/screens/home_shell.dart` (liste `found` de la recherche et `_fullMenu`) |
| U6 | Mêmes chiffres partout : retards (tableau de bord RH ≠ page Retards), demandes (1 ≠ 0) | petit | `mobile/lib/screens/space_dashboards.dart`, `mobile/lib/screens/hr_screen.dart` |
| U7 | Mettre « Déclarations » (CNSS, impôts) dans le menu Paie et dans la recherche | petit | `mobile/lib/screens/home_shell.dart`, `mobile/lib/screens/hr_extra_screens.dart` |

### Important

| # | Préconisation | Effort | Écran / fichier |
|---|---|---|---|
| I1 | Espace « Gestion » (ou Finances en tête du menu Service pour le propriétaire) : Factures, Dépenses, Banque, Bilan du mois, Comptabilité, Déclarations | petit à moyen | `mobile/lib/screens/home_shell.dart`, `mobile/lib/ui/space_dock.dart` |
| I2 | Un seul « Envoyer au comptable » : e-mail du comptable enregistré, liste de contrôle avant envoi, dossier unique (pièces, journaux, grand livre, balance, bilan, paie) | moyen | `mobile/lib/screens/accounting_screen.dart`, `mobile/lib/screens/management_screen.dart`, `mobile/lib/screens/settings_screen.dart`, `backend/src/Service/Export/AccountingExport.php` |
| I3 | Journal et grand livre : en-têtes « Débit / Crédit », solde écrit comme dans la balance (sans signe moins) | petit | `mobile/lib/screens/accounting_screen.dart` |
| I4 | Faire relire par un expert-comptable : stock absent du bilan, avances sur salaire en charge 640 | moyen | `backend/src/Service/Accounting/GeneralLedger.php` |
| I5 | Pastrami et le résumé du soir dans la langue choisie de l'appli (pas de dialecte en lettres latines pour un utilisateur francophone) | petit | `mobile/lib/ui/pastrami.dart`, `mobile/lib/screens/evening_summary.dart`, `backend/src/Command/SendEveningSummaryCommand.php` |
| I6 | Bulle Pastrami qui ne cache plus les montants (téléphone et ordinateur), et qu'on peut masquer | petit | `mobile/lib/ui/pastrami.dart`, `mobile/lib/ui/layout.dart` |
| I7 | Salariés et contrats : liste des salariés en haut, alertes regroupées, doublons supprimés | petit | `mobile/lib/screens/hr_screen.dart` |
| I8 | Dossier salarié : un seul bouton « Modifier » par bloc, alerte « aucun contrat », étiquette Payé / Clôturé sur chaque bulletin | petit à moyen | `mobile/lib/screens/hr_screen.dart` |
| I9 | Demandes : bouton « Décider sans attendre l'avis du gérant » pour le propriétaire ; badge seulement si une action est possible | petit | `mobile/lib/screens/staff_screen.dart`, `mobile/lib/screens/home_shell.dart` |
| I10 | Vérifier la facture : barre fixe en bas (total saisi / total lu, bouton Valider toujours visible) | petit | `mobile/lib/screens/invoice_screen.dart` |
| I11 | Pointage et retards aussi dans l'espace RH ; oublis de pointage signalés à l'étape « Contrôler » de la paie | petit | `mobile/lib/screens/home_shell.dart`, `mobile/lib/screens/payroll_campaign.dart` |
| I12 | Calendrier des déclarations (CNSS du trimestre, retenues à la source, TVA) avec dates limites et rappels | gros | `mobile/lib/screens/hr_extra_screens.dart` (et nouvel écran), serveur |
| I13 | Dépenses : phrase « facture → Factures et papiers / sans facture → ici », bouton en double supprimé | petit | `mobile/lib/screens/expenses_screen.dart` |
| I14 | Banque et caisse : salaires, CNSS et impôts à verser dans « À payer dans les 30 jours » | moyen | `mobile/lib/screens/treasury_screen.dart`, serveur trésorerie |
| I15 | Réglages : rubrique « Mon comptable et mes déclarations » (e-mail du comptable, matricule fiscal, exercice, TVA) | moyen | `mobile/lib/screens/settings_screen.dart` |

### Confort

| # | Préconisation | Effort | Écran / fichier |
|---|---|---|---|
| C1 | Un seul modèle d'en-tête de page pour toute l'appli | moyen | `mobile/lib/ui/layout.dart` et les écrans concernés |
| C2 | Mêmes mots partout : « Fermer la caisse » (pas « Clôture de caisse »), « Lancer la paie » (pas « Paie du mois » / « Calculer la paie »), « Demandes » | petit | `home_shell.dart`, `documents_screen.dart`, `hr_screen.dart`, `staff_screen.dart` |
| C3 | Montant écrit sous chaque barre du graphique « Paie du mois par salarié » | petit | `mobile/lib/screens/space_dashboards.dart` |
| C4 | Bascule Année / Mois décollée du sous-titre et du bouton Envoyer ; cartes Produits / Charges / Bénéfice pleine largeur sur téléphone | petit | `mobile/lib/screens/accounting_screen.dart` |
| C5 | Export (Imprimer / Excel) du grand livre d'un compte | petit | `mobile/lib/screens/accounting_screen.dart` |
| C6 | Paie sur téléphone : seule l'étape en cours est ouverte | moyen | `mobile/lib/screens/payroll_campaign.dart` |
| C7 | Texte secondaire en 14 px et option « Texte plus grand » | petit | `mobile/lib/ui/tokens.dart`, `mobile/lib/screens/settings_screen.dart` |
| C8 | « Catégorie 3 » expliquée (convention, poste) | petit | `mobile/lib/screens/hr_screen.dart` |
| C9 | « Mode de vente : pas encore choisi » corrigé quand la caisse est déjà utilisée | petit | `mobile/lib/screens/space_dashboards.dart` |
| C10 | Fiche fournisseur : « vous lui devez X DT » et bouton Payer | petit | `mobile/lib/screens/suppliers_screen.dart` |

---

### Idée pour la suite : une page « Boucler le mois »

Une seule page, dans l'espace Gestion, qui liste les cases à cocher de la fin de mois avec leur état et un bouton pour chacune :

- factures vérifiées ;
- fournisseurs payés ;
- dépenses saisies ;
- demandes traitées ;
- pointage corrigé ;
- paie clôturée ;
- salaires versés ;
- déclarations préparées ;
- envoi au comptable.

Quand tout est vert, le bouton « Envoyer au comptable » s'active. Ce serait la réponse la plus directe au besoin de l'administratif, et le premier pas vers l'idée de « remplacer le comptable ». Cela suppose d'abord que les chiffres soient cohérents entre les pages (préconisations U1 à U3).
