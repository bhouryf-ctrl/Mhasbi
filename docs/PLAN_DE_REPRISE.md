# Plan de reprise après incident

Ce document dit quoi faire si Mhasbi tombe en panne, si des données sont perdues ou si un accès est volé.
Il est écrit pour être suivi pas à pas, même sans être informaticien.

## 1. Ce qui existe aujourd'hui

| Élément | Où | Sauvegardé ? |
|---|---|---|
| Code de l'application | GitHub (dépôt mhasbi), branche de production `claude/new-session-k05y5h` | Oui : tout l'historique est dans Git |
| Base de données (cafés, ventes, stock, paie…) | Render, base PostgreSQL 16 | **Seulement si la sauvegarde de nuit est activée** (voir 2) : le plan gratuit de Render n'en fait aucune |
| Photos des factures et documents | Disque du serveur Render | **Non** sur le plan gratuit : le disque est effacé à chaque redémarrage. Il faut le plan Starter avec un disque monté sur `/var/data` (`DOCUMENT_STORAGE_DIR=/var/data/storage`) |
| Réglages secrets (clé IA, e-mail, WhatsApp) | Variables d'environnement Render | À noter aussi dans un gestionnaire de mots de passe : Render ne les montre plus une fois perdues |
| Clé de signature de l'APK Android | Hors du dépôt (`.cle-apk-a-garder/`) et dans les secrets GitHub | Garder une copie hors ligne : sans elle, aucune mise à jour de l'appli Android n'est possible |

## 2. Activer la sauvegarde de nuit (une seule fois)

La sauvegarde (`.github/workflows/sauvegarde.yml`) copie la base chaque nuit à 2 h 43 (heure UTC), la **chiffre**,
puis la garde 30 jours dans GitHub. Elle ne fait rien tant que ces deux secrets ne sont pas ajoutés.

1. Sur Render, ouvrir la base, puis **Connect** et copier l'**External Database URL**.
2. Sur GitHub, ouvrir le dépôt, puis **Settings > Secrets and variables > Actions > New repository secret** :
   - `SAUVEGARDE_DATABASE_URL` : l'adresse copiée ;
   - `SAUVEGARDE_PHRASE` : une phrase longue (au moins 6 mots), **notée aussi ailleurs** (gestionnaire de mots de passe, papier au coffre).
     Sans cette phrase, la sauvegarde est illisible, même pour vous.
3. Dans **Actions > Sauvegarde**, cliquer sur **Run workflow** pour faire une première copie, puis vérifier qu'un fichier
   `mhasbi-AAAA-MM-JJ` apparaît en bas de la page de l'exécution.

Le dépôt est public : c'est pour cela que la copie est chiffrée. Ne jamais déposer une copie non chiffrée sur GitHub.

## 3. Restaurer la base

À faire sur un ordinateur avec PostgreSQL 16 (`pg_restore`) et GPG installés.

1. Dans GitHub, **Actions > Sauvegarde**, choisir la dernière exécution réussie et télécharger le fichier.
2. Déchiffrer (la phrase secrète est demandée) :
   `gpg -d mhasbi-AAAA-MM-JJ.dump.gpg > mhasbi.dump`
3. **D'abord dans une base vide**, pour vérifier : créer une nouvelle base sur Render (ou en local), puis
   `pg_restore --no-owner --no-privileges -d "ADRESSE_DE_LA_BASE_VIDE" mhasbi.dump`
4. Vérifier quelques chiffres connus (nombre de cafés, dernière clôture de caisse).
5. Basculer : remplacer `DATABASE_URL` du service Render par l'adresse de la base restaurée, puis relancer le service.
   Les migrations s'appliquent seules au démarrage.
6. Effacer `mhasbi.dump` de l'ordinateur une fois fini.

Perte maximale avec la sauvegarde active : la journée en cours (depuis 2 h 43 la nuit).

## 4. Le site ne répond plus

1. Regarder l'état du service sur Render (onglets **Events** et **Logs**).
2. Si le dernier déploiement a échoué ou casse l'application : dans Render, **Rollback** vers le déploiement précédent qui marchait.
3. Si la base est pleine ou arrêtée : la base gratuite de Render a une durée limitée ; passer au plan payant avant sa date de fin.
4. Prévenir les cafés (WhatsApp) : le service reprend, rien n'est à ressaisir si la base est intacte.

## 5. Un accès est volé ou un secret a fuité

| Ce qui a fuité | Quoi faire tout de suite |
|---|---|
| Mot de passe d'un propriétaire | Le back-office Mhasbi lui donne un mot de passe provisoire : toutes ses sessions sont fermées et sa double authentification est remise à zéro |
| Mot de passe d'un gérant ou employé | Le propriétaire lui donne un mot de passe provisoire (Réglages > Comptes et accès) |
| Compte administrateur Mhasbi | Changer son mot de passe, activer la double authentification (Mon compte) |
| Clé IA, e-mail ou WhatsApp | La révoquer chez le fournisseur, en créer une nouvelle, la remplacer dans les variables Render |
| Adresse de la base | Dans Render, changer le mot de passe de la base, puis mettre à jour `DATABASE_URL` et le secret `SAUVEGARDE_DATABASE_URL` |

Puis : regarder les journaux Render pour voir ce qui a été fait avec l'accès volé.

## 6. Tester ce plan

Une fois par trimestre : restaurer la dernière sauvegarde dans une base vide (étape 3, sans basculer) et vérifier les chiffres.
Une sauvegarde jamais relue n'est pas une sauvegarde.
