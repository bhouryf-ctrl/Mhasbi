# Évaluation de Mhasbi par 7 experts (agents IA)

Décembre 2026. Chaque expert a lu le code, lancé les tests et utilisé l'application locale (comptes de démonstration).
Les rapports détaillés ne sont pas dans le dépôt ; voici la synthèse. Les taux légaux et fiscaux cités restent à faire vérifier par un expert-comptable tunisien.

## Notes

| Angle | Note | En une phrase |
|---|---|---|
| Ergonomie, facilité | 6,5/10 | Chaleureuse et pensée café, mais trop de pages et plusieurs noms pour la même chose |
| Comptabilité | 5/10 | Partie double saine, mais pas de soldes d'ouverture, dettes envers l'État jamais soldées, pas de déclaration de TVA |
| RH et paie | 7,5/10 | Paie tunisienne solide ; erreurs sur le mois d'embauche et l'impôt des primes ; pas de fichiers officiels |
| Analyses | 6/10 | Consignes claires, mais seulement le chiffre d'affaires : ni marge, ni Ramadan, ni année précédente |
| Service et caisse | 6,5/10 | Bonne base terrain ; pas de D17 ni de crédit client, pas de caisse sans réseau |
| Restaurants | 6/10 | Réservations et coût matière là ; salle et caisse ne peuvent pas tourner ensemble, pas d'addition par table |
| Salons de thé-pâtisserie | 4/10 | Pas de type d'activité dédié, ni production du jour, invendus, commandes de gâteaux, vente au poids |
| Sécurité | 7/10 | Séparation des cafés et pages publiques propres ; restent la fraude interne et les abus sans plafond |

## Propositions par priorité

### Urgent (erreurs de chiffres ou de sécurité)
1. **Sécurité :** un employé peut passer un ticket ou une commande payé en espèces en « carte », même sur une caisse validée, sans trace. Réserver ce changement au gérant ou au propriétaire, l'interdire sur une caisse validée, le noter dans l'historique. Effort : petit.
2. **Sécurité :** le réglage « le gérant ne voit pas l'argent » se contourne par l'accueil, les ventes et Ma journée. Effort : petit.
3. **Sécurité :** plafonner la lecture des factures par l'IA et l'espace disque par café ; limiter inscriptions, invitations et réservations en ligne (3 fausses réservations suffisent à afficher « complet ») ; redemander le mot de passe pour activer la double authentification. Effort : moyen.
4. **Paie :** mois d'embauche au prorata (un salarié embauché le 20 touche un mois complet). Effort : petit.
5. **Paie :** impôt des primes et heures en plus calculé sans les multiplier par 12 ; pourboires versés sur la paie. Méthode à valider par un expert. Effort : petit à moyen.
6. **Comptabilité :** bilan d'ouverture et exercice comptable (aujourd'hui la banque du restaurant de démo est négative de près d'un million), alerte sur les soldes impossibles. Effort : moyen.
7. **Comptabilité :** bouton « J'ai payé » dans Déclarations (TVA, CNSS, IRPP) pour solder la dette envers l'État, et empêcher qu'un paiement saisi en dépense compte deux fois. Effort : petit à moyen.
8. **Analyses :** l'anti-fuite affiche « Normal, 0 DT » alors qu'aucun stock n'a été compté ; corriger les objectifs produits gonflés de 18 % par l'arrondi ; aligner les chiffres de l'accueil et des analyses. Effort : petit.

### Important (ce qui manque pour le métier)
9. **Caisse :** paiements D17 et crédit client « kredi » (qui doit combien, bouton « il a payé »). Effort : moyen.
10. **Caisse :** encaisser sans réseau, sans double ticket ; donner la caisse aux employés choisis (sans l'annulation). Effort : gros.
11. **Caisse :** heure de fin de journée réglable (4 h du matin pour les soirées et le Ramadan) ; fond de caisse et sorties du tiroir à la fermeture. Effort : moyen.
12. **Ergonomie :** un seul bouton « Finir ma journée » (comptage, reste et casse, argent de la caisse, résumé) et un seul nom par chose. Effort : moyen.
13. **Ergonomie :** Pastrami ne cache plus l'écran de travail ; salutation selon l'heure ; guide « Pour bien démarrer » (prénom, prix des produits de départ à 0 DT). Effort : petit à moyen.
14. **Restaurants :** salle et caisse ensemble, commande prise par le serveur pour une table, addition par table et partagée ; carte en ligne rangée entrées, plats, desserts. Effort : gros.
15. **Salons de thé :** type d'activité « Salon de thé, pâtisserie » avec son catalogue ; production du jour et invendus avec quantité conseillée pour le lendemain ; commandes de gâteaux (date de retrait, acompte, rappel) ; vente au poids. Effort : gros.
16. **Comptabilité :** déclaration de TVA mensuelle (régime réel ou forfaitaire, par taux, report du crédit, alerte articles à 0 %). Effort : moyen.
17. **Paie :** fichiers officiels (déclaration trimestrielle CNSS, retenues à la source, déclaration annuelle, certificats de retenue) ; bulletin et attestations en arabe. Effort : gros.
18. **Analyses :** marge par plat et matrice de la carte (popularité × marge) ; calendrier tunisien (Ramadan, Aïd, vacances) et comparaison avec l'an dernier. Effort : moyen.

### Plus tard
19. Prévision des achats de la semaine reliée au bon de commande. 20. Plat du jour, menus, vente à emporter et livraison, écran de cuisine. 21. Retenue à la source, immobilisations et amortissements, avoirs fournisseurs, verrouillage des mois. 22. Traduction tounsi complète, carte QR en arabe, recherche qui comprend le tounsi et les fautes. 23. Absences maternité et événements familiaux. 24. `docs/FONCTIONS_PAR_ACTIVITE.md` à remettre à jour (réservations déjà livrées).

## Suite donnée aux 8 points urgents (décembre 2026)

1. **Paiement d'un ticket changé** : chaque changement est tracé (« espèces → carte par …, le … »). Un employé ne corrige que ses tickets du jour ; le reste est réservé au gérant.
2. **Gérant sans les chiffres d'argent** : les Analyses et les périodes de plus d'un mois lui sont fermées ; il garde l'écran du jour, utile à son travail. Le texte du réglage le dit.
3. **Abus** : limites par jour sur les photos envoyées (150 pages, 400 Mo) et les comptes créés (30) ; réservations en attente plafonnées à la moitié de la salle ; mot de passe demandé pour activer la double vérification.
4. **Mois d'embauche** : payé à partir du jour d'arrivée.
5. **Primes et heures en plus** : impôt calculé au taux marginal de l'année, sans multiplier la prime par 12. Méthode à faire confirmer par un expert-comptable ; les pourboires versés par la paie restent à traiter.
6. **Soldes de départ** : la trésorerie de départ (Banque et caisse) et les mois précédents sont reportés en début de période ; alertes sur caisse négative, banque à découvert, fournisseurs trop payés.
7. **Paiements à l'État** : bouton « J'ai payé » dans Déclarations (CNSS, impôts retenus, TVA, TFP et FOPROLOS). La dette envers l'État baisse, sans charge comptée deux fois. Salaires et charges sociales ne se saisissent plus en dépense quand la paie est tenue dans Mhasbi. La TVA déductible est imputée sur la TVA collectée à la fin de chaque mois.
8. **Analyses** : l'anti-fuite affiche « Pas encore mesuré » sans comptage de stock, et une case grise « Stock pas compté » au lieu de vert ; objectifs du jour arrondis au plus proche, sans objectif pour les produits rarement vendus ; les écrans disent sur quels jours l'évolution est calculée et quelle part des ventes est encore « à vérifier » (non comptée sur l'Accueil).

## Suite donnée aux points importants (décembre 2026)

9. **D17 et crédit client :** fait. D17 compte comme paiement par carte ou banque. Pour chaque client, l'appli montre ce qu'il doit, avec un bouton « Il a payé ».
10. **Caisse sans réseau et employés choisis :** fait. La vente est gardée sur l'appareil puis envoyée une seule fois, sans double ticket. Le propriétaire choisit qui a la caisse. L'annulation reste au gérant.
11. **Fin de journée et tiroir :** fait. L'heure de fin de journée se règle (4 h du matin possible). Le fond de caisse et les sorties du tiroir sont comptés à la fermeture.
12. **« Finir ma journée » :** fait. Un seul bouton en quatre étapes, et un seul nom par chose.
13. **Pastrami et démarrage :** fait.
    - Pastrami se range au bord pendant le défilement et se cache quand on écrit.
    - La salutation dépend de l'heure.
    - Un guide « Pour bien démarrer » est ajouté, et le prénom est demandé à l'inscription.
14. **Restaurants :** fait.
    - Nouveau mode « Salle et caisse ».
    - Le serveur prend la commande d'une table.
    - L'addition se fait par table. Elle peut être partagée en 1 à 6 parts, chacune avec son moyen de paiement.
    - La carte en ligne est rangée : entrées, plats, desserts, boissons.
15. **Salons de thé :** fait.
    - Nouvelle activité « Salon de thé, pâtisserie », avec son catalogue.
    - Vente au poids en caisse : prix au kilo × grammes.
    - Production du jour et invendus, avec une quantité conseillée et sa raison.
    - Carnet de commandes de gâteaux : date de retrait, acompte, rappel la veille et le jour même.
    - Ce qui a été décidé :
      - la production n'enlève rien du stock ;
      - la vente du gâteau est encaissée au retrait, comme d'habitude.
16. **Déclaration de TVA :** fait (Finances › Déclaration de TVA).
    - Choix du régime : réel ou forfaitaire.
    - TVA collectée par taux, TVA déductible (factures et charges), crédit du mois d'avant.
    - Résultat : à payer ou à reporter.
    - Dates limites et alerte sur les articles vendus à 0 %.
    - Au forfait, il n'y a pas de déclaration mensuelle de TVA.
17. **Paie, papiers officiels :** en partie.
    - L'état trimestriel CNSS et l'état annuel des retenues (IRPP, CSS) existaient déjà, à imprimer ou à ouvrir dans un tableur.
    - Ajout du **certificat de retenue** par salarié et par année, dans la fiche du salarié.
    - **Pas fait :**
      - le fichier de télédéclaration CNSS, car son format officiel n'est pas deviné ;
      - le bulletin et les attestations en arabe : la traduction est mise de côté pour l'instant.
18. **Analyses :** fait.
    - « Marge par plat » : chaque article est classé « vedette », « gros vendeur peu rentable », « rentable mais peu vendu » ou « peu vendu, peu rentable », avec un conseil.
    - « Calendrier tunisien » : Ramadan, Aïd, fériés et vacances à venir, avec l'effet sur les ventes et la comparaison avec l'an dernier.

**À faire vérifier par un comptable :**
- les dates limites de la TVA (le 15 ou le 28 du mois suivant) ;
- le modèle du certificat de retenue ;
- les dates des fêtes religieuses et des vacances scolaires, qui sont prévues ou approchées.
