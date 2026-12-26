# Inventaire de la plateforme Mhasbi

État relevé le 23 décembre 2026 dans le code (branche `claude/new-session-k05y5h`, commit `a058232`, la version en ligne sur https://mhasbi-pjkj.onrender.com/app/).

Sources lues : la carte de la plateforme (`backend/config/pastrami/platform_map.json`), le menu (`mobile/lib/screens/home_shell.dart`), les formules (table `plan`, servie par `GET /api/subscription`, et l'énumération `backend/src/Enum/Feature.php`), le démarrage (`deploy/start.sh`), l'hébergement (`render.yaml`, `Dockerfile`).

## Statuts

- **Disponible** : le code est en ligne et fonctionne sans réglage particulier.
- **Selon configuration** : le code est en ligne, mais le service ne marche que si une variable est renseignée dans Render. Je n'ai pas pu lire les variables Render : ces services sont présentés comme « Bientôt » dans les présentations, tant que vous n'avez pas confirmé qu'ils sont actifs.
- **Feuille de route** : idée pas encore développée.

## Formules (lues dans l'application)

| Formule | Prix par mois | Prix à l'année | Phrase de présentation |
|---|---|---|---|
| Essentiel | 29 DT | 290 DT | Pour le gérant qui veut maîtriser son stock et ses achats. |
| Pro (marquée « Recommandée ») | 69 DT | 690 DT | Pour le café avec une équipe en service. |
| Premium (code `complet`) | 99 DT | 990 DT | Pour gérer toute l'équipe, jusqu'à la paie. |

- Essai gratuit : 30 jours, avec la formule la plus complète (`Subscriptions::TRIAL_DAYS = 30`).
- Paiement : virement bancaire, D17 ou espèces.
- L'année revient à 10 mois payés (« 2 mois offerts » sur la page des formules).
- **Inclus dans toutes les formules** : stock, factures, clôtures de caisse, tableau de bord, Ma journée, articles et prix, fournisseurs, demandes RH, Pastrami, le **bilan du mois avec la TVA**. La **comptabilité générale** (grand livre, balance, bilan) et **l'espace Analyses** sont dans Pro et Premium ; les déclarations restent dans Premium (liées à la paie).
- **Ce que chaque formule ajoute** :
  - **Essentiel** : carte en ligne (QR code), bon de commande fournisseur, export comptable, comptage des ventes ; caisse (tickets) en plus pour une boulangerie ou une boutique.
  - **Pro** = Essentiel + lecture des photos, passation de service (fin de service), trésorerie et charges, commande express à table, caisse (tickets), réservations, contrôle anti-fuite, résumé du soir sur WhatsApp, partenaires et remises.
  - **Premium** = Pro + planning et présence, paie, anti-fuite par équipe et alertes.

## Espace Service

| Écran | À quoi il sert | Ce qu'il apporte au gérant | Formule | Statut |
|---|---|---|---|---|
| Accueil (tableau de bord) | Bandeau du jour, objectif, choses à faire, ventes (jour, 7 j, 30 j), jours forts, meilleurs articles, catégories, banque et caisse, stock, anti-fuite, équipe, phrases d'analyse, fil de la journée | Savoir en un coup d'œil où en est le café | Toutes | Disponible |
| Ma journée et Résumé du jour | Ventes, sorties d'argent, solde et état de la caisse jour par jour ; résumé à partager | Le point du soir sans calcul | Toutes | Disponible |
| Caisse (tickets) | Le serveur touche les articles, espèces ou carte, monnaie à rendre, ticket numéroté | Chaque vente enregistrée, le stock baisse aussitôt (ticket non fiscal) | Pro | Disponible |
| Commandes des tables | Commandes passées par QR code : à valider, en préparation, servies ; plan de salle | Moins d'allers-retours, commandes sans erreur | Pro | Disponible |
| Compter les ventes | Saisir les ventes article par article pour un service, puis valider ; vente partenaire | Les ventes du jour sans caisse enregistreuse | Essentiel | Disponible |
| Fin de service (passation) | Compter ce qui reste et ce qui est cassé pour les produits suivis (charbon, verres, chicha…) | Chaque équipe répond de son service | Pro | Disponible |
| Fermer la caisse | Ajouter le ticket ou bordereau de clôture (photos ou PDF) en 4 étapes | Contrôle de caisse : juste ou écart | Toutes | Disponible (saisie à la main) |
| Sorties d'argent | Dépenses du mois, charges récurrentes, ajout à la voix | Plus de dépenses oubliées | Pro (trésorerie) | Disponible |
| Stock et pertes | Valeur du stock, niveaux par rapport au seuil, inventaire, pertes et casses, perte à la voix | Savoir ce qu'il reste et ce qui se perd | Toutes | Disponible |
| Commandes fournisseurs | Quantités à racheter proposées d'après le seuil, regroupées par fournisseur | La commande est prête, il n'y a plus qu'à l'envoyer | Essentiel | Disponible |
| Recevoir une facture | Facture fournisseur (photos ou PDF) ; les achats entrent en stock après vérification | Stock et dettes fournisseurs à jour | Toutes | Disponible (saisie à la main) |
| Lecture automatique des photos (factures, tickets) | Les photos sont lues par l'IA et les lignes préremplies | Moins de saisie | Pro | Selon configuration (`ANTHROPIC_API_KEY`) : la carte de Pastrami la dit indisponible pour l'instant, donc **Bientôt** |
| Fournisseurs | Ce qu'il reste à payer, retards, achats | Ne plus oublier une échéance | Toutes | Disponible |
| Contrôle anti-fuite | Consommation attendue d'après les ventes et les recettes, comparée au stock compté ; argent manquant en caisse ; carte jours × services ; 5 plus gros écarts ; fiabilité | Savoir où part le stock | Pro (par équipe : Premium) | Disponible |
| Articles et prix | Articles, prix, TVA, recettes (ingrédients), produits du stock et seuils | La base de tous les calculs | Toutes | Disponible |
| Tables et QR codes | Nombre et plan des tables, QR codes à imprimer | Mise en place de la commande à table | Pro | Disponible |
| Carte en ligne (QR) | Page publique de la carte avec photos | La carte toujours à jour sur le téléphone du client | Essentiel | Disponible |
| Partenaires et remises | Conventions avec entreprises, clubs, écoles : remise, plafonds, cartes membres, relevé mensuel | Des clients fidèles, remises contrôlées | Pro | Disponible |
| Bilan du mois | Ventes HT, marchandises utilisées, marge brute, charges, salaires, TVA collectée, déductible et à payer, comparaison | Savoir si le mois est gagnant | Toutes | Disponible (chiffres indicatifs, à valider avec le comptable) |
| Banque et caisse | Disponible, caisse, banque, mouvements, courbe du solde, à payer sous 30 jours, contrôle de caisse | La trésorerie claire | Pro | Disponible |
| Factures et documents | Factures et clôtures envoyées, ce qui reste à vérifier | Tous les papiers au même endroit | Toutes | Disponible |
| Export comptable | Archive ZIP pour le comptable | Moins d'allers-retours avec le comptable | Essentiel | Disponible |
| Pointage | Présence du jour par service : présent, en retard, absent, remplaçant | Les retards comptés sans discussion | Premium (planning) | Disponible |
| Retards et heures en plus | Pointage du mois par employé | La base de la paie | Premium | Disponible |

## Espace Ressources humaines

| Écran | À quoi il sert | Formule | Statut |
|---|---|---|---|
| Tableau de bord RH | Paie réglée, demandes, contrats qui finissent, paie par salarié, retards (propriétaire) | Toutes ; la partie paie est en Premium | Disponible |
| Planning | Horaires de la semaine par personne ou par poste : générer, recopier, partager ; l'employé voit le sien | Premium | Disponible |
| Demandes de l'équipe | Congés, arrêts maladie, avances, documents : avis du gérant puis décision du propriétaire | Toutes | Disponible |
| Salariés et contrats | Fiche de chaque salarié, bulletins des 12 derniers mois, contrat, primes, solde de tout compte | Premium | Disponible |
| Paie du mois | Bulletins tunisiens (CNSS, IRPP, CSS), avances, paiements, pourboires partagés | Premium | Disponible (calculs indicatifs, à valider avec le comptable) |

## Espace Comptabilité

Le bilan du mois, la banque et caisse, les sorties d'argent, les factures et l'export, décrits plus haut dans l'espace Service, sont aussi rangés ici. Le gérant et l'employé ne voient cet espace que s'ils ont le droit de voir l'argent.

| Écran | À quoi il sert | Formule | Statut |
|---|---|---|---|
| Tableau de bord comptable | Résultat du mois, ventes HT et marge brute, TVA à payer, salaires du mois, plus grosses dépenses, alertes (paie non clôturée, déclarations) | Toutes | Disponible |
| Comptabilité (grand livre et bilan) | Comptabilité en partie double tirée des clôtures validées, factures, dépenses, paies clôturées et virements : journal des écritures, grand livre par compte, balance des comptes, état de résultat, bilan ; année ou mois ; bouton « Envoyer au comptable » | Pro, Premium | Disponible (comptes du système comptable tunisien proposés par Mhasbi, à vérifier par le comptable) |
| Bilan du mois, Banque et caisse, Dépenses, Factures et papiers | Voir l'espace Service | Voir plus haut | Disponible |
| Contrôle anti-fuite | Aussi accessible depuis cet espace | Pro | Disponible |
| Bulletins de paie | Tous les bulletins, période par période | Premium | Disponible |
| Déclarations | CNSS du trimestre, impôts retenus sur les salaires (IRPP) à verser | Premium | Disponible (montants indicatifs ; le format officiel de dépôt CNSS n'est pas produit) |

## Espace Analyses

Ouvert au gérant et au propriétaire. Aucune table à part : tout est recalculé à partir des ventes enregistrées et de l'historique importé.

| Écran | À quoi il sert | Formule | Statut |
|---|---|---|---|
| Vue d'ensemble des ventes | Bandeau du mois, puis le bloc « Pour décider » : objectif du mois et montant à vendre par jour, cette semaine contre la précédente, produits à relancer, jour à renforcer, stock de la saison qui vient, vendre plus à chaque table ; puis les chiffres (12 mois, jours forts, meilleurs articles, catégories) | Pro, Premium | Disponible |
| Comparer et agir | Un jour, une semaine, un mois ou une année comparé à la période d'avant, à la moyenne des 4 précédentes ou à une autre date ; pistes chiffrées pour vendre plus | Pro, Premium | Disponible |
| Types et saisons | Ventes par famille et par type (plats, vins, bières…), mois par mois ; produits qui se vendent plus l'été ou l'hiver, pour préparer le stock | Pro, Premium | Disponible |
| Produits et tendances | Chaque produit mois par mois | Pro, Premium | Disponible |
| Objectifs du jour | À vendre aujourd'hui, par serveur | Pro, Premium | Disponible |
| Tableaux des ventes | Jour par jour, mois par mois, par jour de la semaine, comme dans Excel | Pro, Premium | Disponible |
| Importer un historique | Ventes passées depuis Excel ou CSV (Date, Produit, Catégorie, Quantité, Prix TTC) ; import du stock et des recettes | Pro, Premium | Disponible (gérant ou propriétaire) |

## Espace Réservations

| Écran | À quoi il sert | Formule | Statut |
|---|---|---|---|
| Tableau de bord des réservations | Aujourd'hui, demain, à confirmer, statistiques (jours, heures, venus / pas venus), lien à partager | Pro | Disponible |
| Réservations (carnet du jour) | Confirmer, refuser, noter l'arrivée ; la table est bloquée sur le plan | Pro | Disponible |
| Page de réservation client | Le client réserve depuis la carte en ligne ; il suit la réponse sur son lien (pas de SMS) | Pro | Disponible |
| Toutes les réservations | Liste et recherche | Pro | Disponible |

## Espace Configuration

| Écran | À quoi il sert | Statut |
|---|---|---|
| Vue d'ensemble | Formule, comptes actifs, mode de vente, lien de la carte | Disponible |
| Comptes et accès | Comptes des employés et des gérants, rôles, invitation par e-mail | Disponible (l'invitation demande `MAILER_DSN` ; sans lui, l'identifiant et le mot de passe provisoire sont donnés à l'écran) |
| Réglages | Établissement, compte, mode de vente, carte en ligne, langue, aide de Pastrami | Disponible |
| Mon abonnement (formules) | Formules, prix, essai, demande de changement | Disponible |

## Services transverses

| Service | Détail | Statut |
|---|---|---|
| 6 espaces et dock | Service, Ressources humaines, Comptabilité, Analyses, Réservations, Configuration ; dock flottant en bas, un menu par espace ; Alt+1 à Alt+4 n'ouvrent que les quatre premiers espaces | Disponible |
| Recherche Ctrl/⌘+K | Cherche dans tous les espaces | Disponible |
| Français / arabe (derja) | Choix de la langue ; l'interface passe de droite à gauche en arabe | Disponible (les textes ajoutés en décembre ne sont pas encore tous traduits) |
| Mode sombre | Palette sombre complète | **Bientôt** : prêt dans le code, mais le choix n'est pas encore proposé aux utilisateurs (`Appearance.offered = false`) |
| Pastrami, l'assistant en derja | Répond en derja (lettres latines ou arabes), ouvre les écrans (« Wassalni lghadi »), montre un bouton (« Warrini win »), lit les chiffres autorisés | Selon configuration (`ANTHROPIC_API_KEY`, modèle par défaut `claude-haiku-5-5`, 50 questions par jour et par établissement). Sans clé, le **mode hors service** répond quand même en derja avec la carte de l'appli : il est Disponible |
| Briefing du matin | Message de Pastrami à l'ouverture, une fois par jour, avec boutons d'action | Disponible (chiffres calculés par le code) |
| Résumé du soir | Chaque soir, à l'heure réglée, le résumé de la journée au propriétaire : dans l'app (carte « Résumé du soir »), par e-mail, par WhatsApp | Dans l'app : Disponible. WhatsApp automatique : selon configuration (`WHATSAPP_TOKEN`, `WHATSAPP_PHONE_NUMBER_ID`, `WHATSAPP_TEMPLATE_RESUME`), donc **Bientôt** ; sans ces variables, le bouton de partage WhatsApp marche à la main. E-mail : selon `MAILER_DSN` |
| Perte et dépense à la voix | Dictée d'une perte ou d'une dépense (reconnaissance vocale du navigateur ou du téléphone) | Disponible |
| Activités | Café et salon de thé, restaurant (réglages et carte de départ adaptés) | Disponible |
| Back-office éditeur | Formules, établissements, demandes d'abonnement | Disponible (compte créé avec `ADMIN_EMAIL` et `ADMIN_PASSWORD`) |
| Notifications push des réservations | Notification au client quand sa réservation change | Disponible sur les navigateurs qui l'acceptent |

## Feuille de route (pas encore développé)

Idées citées dans la mission, sans code dans le dépôt :

- inventaire tournant ;
- kridi (crédit client) ;
- paiement mobile intégré ;
- multi-établissements pour un même propriétaire ;
- caisse homologuée (fiscale) ;
- SMS au client pour les réservations.

## Ce que je n'ai pas pu vérifier en ligne

- **Variables Render** (`ANTHROPIC_API_KEY`, `PASTRAMI_MODEL`, `WHATSAPP_*`, `MAILER_DSN`) : l'accès à la liste des variables m'a été refusé. Leur état est donc déduit du code, avec un statut prudent (« Bientôt »).
- **Connexion au compte démo en ligne** : son mot de passe est un secret que je ne lis pas. Les captures viennent de la même version (commit `a058232`), lancée localement avec les données de démonstration du dépôt.
- **Pastrami et les nouveaux espaces** : la carte de la plateforme (`platform_map.json`, 27 écrans) ne décrit pas encore les espaces Comptabilité et Analyses ; Pastrami ne sait donc pas encore y emmener l'utilisateur.
- **Pastrami avec l'IA** : en local, il n'y a pas de clé d'API. La conversation capturée montre donc le mode hors service (vraie réponse en derja du guide intégré), pas une réponse du modèle.
