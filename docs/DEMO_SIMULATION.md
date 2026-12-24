# Démo complète : simulation de A à Z

Restaurant de démonstration **« Resto Démo Complet »** : une année entière de données (carte, ventes, achats, charges, équipe de 14 personnes, paie, planning), plus une **journée en cours** déjà jouée sur toutes les fonctions. Toutes les données sont fictives.

Adresse : https://mhasbi-pjkj.onrender.com/app/
Mot de passe : le même pour les cinq comptes (celui de la démo).

| Rôle | Compte | Qui |
|---|---|---|
| Propriétaire | demo@mhasbi.test | voit tout : argent, comptabilité, paie, réglages |
| Gérant | demo.gerant@mhasbi.test | équipe, planning, stock, avis sur les demandes |
| Caisse | demo.salarie@mhasbi.test | Nour, caissière |
| Serveur | demo.serveur@mhasbi.test | Aymen, serveur |
| Cuisine | demo.cuisine@mhasbi.test | Sonia, cuisinière |

La démo est créée une seule fois, au démarrage du serveur, après les autres démos. Comptez une dizaine de minutes après la mise en ligne.

---

## Ce qui est déjà en place pour aujourd'hui

- **Salle** : 12 tables (8 de 4 places, 4 de 6 places), en mode « commandes à table et caisse ».
- **Commandes** :
  - table 2 servie et payée, avec le paiement changé d'espèces à carte (visible à la clôture) ;
  - table 3 payée en deux (moitié en espèces, moitié par carte) ;
  - table 4 encore à table, l'addition attend.
- **Caisse** : trois ventes au comptoir, dont une avec la remise partenaire **LAC15** (Banque du Lac, −15 %).
- **Réservations** :
  - ce soir, Famille Ben Salah, 4 personnes, table 1 ;
  - demain midi, Société Medina, 10 personnes, sur deux tables réunies ;
  - dans deux jours, M. Gharbi, 2 personnes ;
  - une demande en ligne à confirmer : Leila M., 3 personnes, demain soir.
- **Demandes RH** :
  - avance de 200 DT (serveur) ;
  - congé (caisse), déjà approuvé par le gérant, en attente du propriétaire ;
  - arrêt maladie avec photo (cuisine) ;
  - absence non payée (cuisine).
- **Pourboires d'hier** : 85 DT, partagés selon les heures.
- **Objectif du jour** : 20 couscous à l'agneau et 30 briks.
- **Stock** : une perte de 500 ml d'huile d'olive (bidon renversé).
- **Dépenses** :
  - réparation de la chambre froide, avec photo de la facture et matricule du fournisseur : la TVA est déduite ;
  - petit matériel, sans facture : la TVA n'est pas déduite, et l'écran le signale.

---

## Le parcours conseillé

### 1. Le serveur (demo.serveur@)
1. Ouvrir **Commandes** : les tables et leur état.
2. Prendre une commande sur une table libre, puis la marquer servie.
3. Ouvrir l'addition de la **table 4** et l'encaisser, en une fois ou en plusieurs parts.
4. Voir l'**objectif du jour** et sa progression.
5. **Mon espace** : planning, pointage, demande d'avance déjà envoyée.

### 2. La caisse (demo.salarie@)
1. Vendre au comptoir, en espèces puis par carte.
2. Faire une vente avec le code partenaire **LAC15**.
3. **Fin de service** : compter le tiroir. L'écart est calculé tout seul.
4. Voir sa demande de congé.

### 3. La cuisine (demo.cuisine@)
1. Voir ses demandes : arrêt maladie avec photo, absence.
2. Voir son planning.

### 4. Le gérant (demo.gerant@)
1. **Réservations** :
   - confirmer la demande de Leila M. et lui donner une table ;
   - voir le groupe sur deux tables réunies ;
   - régler le rappel automatique.
2. **Demandes de l'équipe** : donner son avis sur l'arrêt maladie et l'absence.
3. **Planning** : la semaine, les alertes (plus de 48 h, repos de moins de 11 h).
4. **Stock** : la perte d'huile, les seuils bas, une commande au fournisseur.
5. **Clôture du jour** : les ventes, les changements de paiement, le contrôle de la caisse.
6. **Pourboires** : ceux d'hier et leur partage.

### 5. Le propriétaire, partie RH (demo@)
1. **Demandes** :
   - valider le congé, déjà approuvé par le gérant ;
   - accorder l'avance de 200 DT, en une fois ou sur plusieurs mois.
2. **Paie** : lancer la campagne du mois (calculer, contrôler, valider avec le mot de passe), puis voir les bulletins.
3. **Fiche d'un salarié** : bulletins sur 12 mois, congés, contrat, augmentation datée.
4. **Départ d'un salarié** : voir le solde de tout compte, sans valider.

### 6. Le propriétaire, partie argent et comptabilité (demo@)
1. **Tableau de bord** : les ventes du jour, du mois, et la comparaison.
2. **Analyses** : tableau des ventes, familles des catégories, saisons et Ramadan, carte (plats stars et plats à revoir), marges.
3. **Sorties d'argent** :
   - la dépense avec facture (TVA déduite) et celle sans facture (avertissement) ;
   - ajouter une photo de facture pour voir la TVA passer en déductible.
4. **Trésorerie** : caisse et banque, dépôts.
5. **Déclaration de TVA** du mois.
6. **Impôts et échéances** : retenues à la source, TCL, acomptes, calendrier.
7. **Comptabilité** :
   - grand livre, balance, résultat, bilan (dont la variation de stock) ;
   - export pour l'expert-comptable.
8. **Partenaires** : Banque du Lac et ce qu'elle doit.

### 7. Le client (sans compte)
1. Ouvrir la **carte en ligne** (lien dans Réservations) et faire une demande de réservation.
2. Sur la page de suivi :
   - accepter les notifications ;
   - changer l'heure ou le nombre de personnes ;
   - annuler.

---

## Recommencer la démo
La démo garde ce que vous saisissez. Pour repartir de zéro, il faut la recréer : un développeur lance `php bin/console app:demo:complete --for=demo --password=…` sur le serveur. Cela efface puis refait le restaurant de démonstration.
