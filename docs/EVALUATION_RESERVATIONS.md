# Évaluation de la partie « Réservations » de Mhasbi

Date : 24 décembre 2026. Lecture du code seulement : aucun fichier de code n'a été modifié.

Ce qui a été lu : le service des réservations (`backend/src/Service/Reservations/Reservations.php`), les deux contrôleurs (`backend/src/Controller/Api/ReservationController.php` pour l'équipe, `backend/src/Controller/ReservationPageController.php` pour le client), les entités `Reservation` et `Cafe` (réglages), les accès (`backend/config/packages/security.yaml`), les limites anti-abus (`backend/config/packages/rate_limiter.yaml`), les pages du client (`backend/templates/reservations/form.html.twig` et `track.html.twig`), les écrans mobiles (`mobile/lib/screens/reservations_screen.dart` et `reservation_checkin.dart`), et les tests.

Tests lancés :
- `tests/Functional/ReservationTest.php` : **6 tests réussis, 111 vérifications**.
- `tests/Unit/Reservations/ReservationRulesTest.php` et `tests/Functional/CafeIsolationTest.php` : **4 tests réussis, 20 vérifications**.

Aucun test ne vérifie qu'un **employé** peut faire entrer un client avec le QR code. C'est justement le défaut le plus grave trouvé (voir C1).

---

## 1) Avis global

**Avis : validable avec réserves. Note : 6,5 / 10.**

La base est solide et bien pensée pour un café ou un restaurant tunisien :
- les heures sont celles de Tunisie ;
- un service qui passe minuit est géré (« samedi 00:30 » compte pour la soirée du samedi) ;
- une même table ne peut pas être réservée deux fois sur le même créneau : un verrou en base l'empêche ;
- le QR code laisse entrer une personne par scan, sans dépasser le nombre de places réservées ;
- un café ne voit jamais les réservations d'un autre ;
- une demande en ligne oubliée est refusée d'office une fois l'heure passée ;
- le carnet affiche une fiche « habitué / à risque » pour chaque client ;
- les messages WhatsApp ou SMS sont prêts à envoyer.

Mais il faut d'abord corriger **un point bloquant** : aujourd'hui, un employé (accueil, serveur) qui scanne le QR code d'un client **reçoit un refus**. Seuls le gérant et le propriétaire peuvent faire entrer les clients par scan. La correction tient en une ligne. Une fois C1 corrigé, la partie peut être validée, avec les réserves « importantes » ci-dessous à traiter dans le mois : jours fermés et Ramadan, capacité désactivée par défaut, données personnelles, spam.

---

## 2) Grille par étape du parcours

| Étape | Résultat | Ce qui a été vérifié |
|---|---|---|
| Le client ouvre le formulaire | Juste | Le formulaire n'apparaît que si les fonctions Réservations et Carte en ligne sont actives, et la réservation en ligne ouverte (`ReservationPageController.php:183-191`). |
| Le client choisit date, heure et nombre de personnes | Juste, avec un manque | Heures proposées de quart d'heure en quart d'heure, jusqu'à 30 min avant la fermeture (`ReservationPageController.php:170-181`). Les heures complètes sont grisées (`form.html.twig:56-76`). **Manque** : aujourd'hui, les heures déjà passées sont quand même proposées ; le serveur les refuse ensuite. |
| Vérifications à l'envoi | Juste | Nom de 2 à 80 caractères, numéro tunisien normalisé, taille du groupe, délai minimal, nombre de jours à l'avance, heures d'ouverture, remarque de 200 caractères au plus (`Reservations.php:53-95`). |
| Jours fermés, horaires différents selon le jour | **Manque** | Une seule plage horaire, la même tous les jours (`Cafe.php:118`, `Reservations.php:75` et `530-543`). Rien ne permet de fermer le lundi, un jour de l'Aïd ou un congé. |
| Ramadan | **Manque** | Pas d'horaires de Ramadan : il faut changer les heures à la main au début et à la fin du mois, sans pouvoir le programmer à l'avance. |
| Capacité (couverts en même temps) | Problème | La règle est juste : les demandes non confirmées comptent au plus pour la moitié des places (`Reservations.php:277-297`). Mais elle est **désactivée par défaut** (`maxCovers = 0`, `Cafe.php:118`). Elle ne s'applique ni quand l'équipe confirme une demande, ni quand elle saisit une réservation. |
| Double réservation d'une table | Juste | Verrou sur la table, puis contrôle de chevauchement (`Reservations.php:442-461`). |
| Doubles demandes d'un même client | Juste | Au plus 3 demandes en attente par numéro, quelle que soit son écriture (`Reservations.php:84-88` et `521-524`). |
| Prévenir l'équipe d'une nouvelle demande | Juste | E-mail au propriétaire et au gérant, plus une notification sur leur téléphone (`Reservations.php:567-590`). |
| Confirmation par l'équipe | Juste | Le passage « à confirmer » → « confirmée » est contrôlé ; la table peut être choisie à ce moment (`Reservations.php:126-142`). Le client est prévenu sur son téléphone s'il a accepté les notifications. |
| Message de confirmation au client | Juste | Le message WhatsApp ou SMS est prêt, avec le lien du QR code et le code d'arrivée (`ReservationController.php:374-381`). L'envoi reste manuel, depuis le téléphone de l'équipe. |
| Refus | Problème | Le motif est demandé (« montré au client »). Mais le client n'est **pas prévenu automatiquement** : pas de notification, seulement le message WhatsApp à envoyer à la main (`Reservations.php:157-175`). |
| Rappel avant l'heure | Juste, mais manuel | La liste « Rappels à envoyer » couvre les 3 heures qui viennent. Elle n'est visible que par le gérant (`ReservationController.php:32`, `Reservations.php:383-389`). Rien ne part si personne n'ouvre l'application. |
| Le client confirme sa venue | Juste | Bouton sur sa page, jusqu'à 30 min après l'heure (`Reservations.php:392-399`). |
| Modification par le client | **Manque** | Le client ne peut qu'annuler. Pour changer d'heure ou de nombre de personnes, il doit appeler ou refaire une demande. |
| Modification par l'équipe | Juste | Contrôles du nom, du numéro, de la taille, de la date, de la durée et des places de la table (`Reservations.php:113-124` et `464-489`). |
| Annulation par le client | Problème | Possible jusqu'à l'heure, depuis son lien (`Reservations.php:201-208`). Mais **l'équipe n'est pas prévenue**. |
| Arrivée avec le QR code (check-in) | **Problème grave** | Le contrôle est juste côté règles : une personne par scan, jamais plus que le groupe (`Reservations.php:181-198`). Mais **un employé reçoit un refus** (voir C1). |
| Arrivée notée depuis le carnet | Juste, avec un risque | Le bouton « Arrivé » marche pour toute l'équipe. Il ne vérifie pas le jour de la réservation (`Reservations.php:162` et `170-173`). |
| Client reparti, table libérée | Juste | Statut « Terminée », la table se libère tout de suite (`Reservations.php:163`). |
| Pas venu (no-show) | Juste, mais manuel | Bouton pour le gérant seulement. Une réservation confirmée dont l'heure est passée reste « Confirmée » si personne ne la marque. |
| Attribution des tables | Juste | Table du même café et active, assez de places, pas de chevauchement (`Reservations.php:442-461`). La table est montrée comme réservée sur le plan de salle 30 min avant l'heure. |
| Gros groupes | Juste, avec un manque | En ligne : 12 personnes au plus par défaut, réglable jusqu'à 60. Par l'équipe : 60 au plus. **Manque** : on ne peut pas réunir plusieurs tables pour une même réservation (il faut choisir « sans table »), et il n'y a pas d'acompte. |
| Fuseau horaire Tunisie | Juste | `Reservations::now()` donne l'heure de Tunis (`Reservations.php:39-42`) ; `deploy/php.ini:8` règle aussi `Africa/Tunis`. |
| Séparation entre cafés | Juste | Chaque réservation chargée par identifiant passe par `own()` (`ApiController.php:43-51`). Tables, codes et liens de suivi sont contrôlés par café (`Reservations.php:221-240`, `ReservationPageController.php:193-201`). Le test d'isolation passe. |
| Droits des employés | Problème | Ce que l'employé peut faire est bien limité : voir le carnet, scanner, noter « arrivé » ou « reparti ». Deux défauts : le scan lui est refusé (C1), et il peut annuler une réservation par le lien du client (I1). |

---

## 3) Erreurs et risques

### Critique

**C1. Un employé ne peut pas faire entrer un client avec le QR code.**
- **Ce qui se passe :** le bouton « Scanner une arrivée » est affiché à toute l'équipe (`mobile/lib/screens/reservations_screen.dart:68`). Le scan lui-même fonctionne (`/api/reservations/check-in` est ouvert aux employés). Mais la validation de l'entrée appelle `/api/reservations/{id}/admit` (`mobile/lib/screens/reservation_checkin.dart:209`). Ce lien n'est ouvert qu'au gérant : la règle d'accès ne laisse passer que `arrived` et `left` (`backend/config/packages/security.yaml:84`), et tout le reste de `/api` est réservé au gérant (`security.yaml:105`). Résultat : l'employé à l'accueil voit la réservation, appuie sur « Entrée » et reçoit « accès refusé ». Le test `ReservationTest.php:122-148` ne vérifie le scan qu'avec le propriétaire.
- **Correction :** dans `security.yaml:84`, remplacer `(arrived|left)` par `(arrived|left|admit)`. Ajouter un test où un compte employé fait entrer un client par scan.

### Important

**I1. Un employé peut annuler une réservation en passant par le lien du client.**
- **Ce qui se passe :** le carnet envoyé à toute l'équipe contient, pour chaque réservation, le lien de suivi du client (`ticketUrl`) et le message prêt à envoyer (`ReservationController.php:34` et `341-347`). Ce lien ouvre la page publique, qui a un bouton « Annuler » (`ReservationPageController.php:153-167`). Un employé, à qui l'annulation est interdite dans l'application (`ReservationController.php:214-216`), peut donc annuler quand même. L'historique indique alors « Annulée par le client » : c'est trompeur.
- **Correction :** ne donner `ticketUrl`, `message` et `reminderMessage` qu'au gérant et au propriétaire. Une autre solution : ne pas permettre l'annulation en ligne dans l'heure qui précède la réservation.

**I2. Pas de jours fermés, pas d'horaires par jour, pas d'horaires de Ramadan.**
- **Ce qui se passe :** une seule plage d'ouverture, identique tous les jours (`Cafe.php:118` ; contrôle dans `Reservations.php:75` et `530-543`). Un client peut réserver un jour de fermeture, l'Aïd ou un jour férié. L'équipe doit alors refuser à la main. Pendant le Ramadan, les horaires changent beaucoup (ouverture après la rupture du jeûne, soirées jusqu'à tard) et il faut tout modifier à la main, le jour même.
- **Correction :**
  - ajouter des horaires par jour de la semaine (avec « fermé ») ;
  - ajouter une liste de dates fermées (Aïd, congés) ;
  - ajouter une période « horaires de Ramadan » avec ses dates de début et de fin ;
  - griser les jours fermés dans le formulaire et les refuser côté serveur.

**I3. La limite de couverts est désactivée par défaut, et l'équipe peut dépasser la capacité sans le voir.**
- **Ce qui se passe :** `maxCovers` vaut 0 par défaut, ce qui veut dire « pas de limite » (`Cafe.php:118`, `Reservations.php:281-283`). Tant que le propriétaire ne règle rien, le formulaire en ligne accepte des demandes sans fin à la même heure, et rien n'est jamais « complet ». De plus, ni la confirmation (`Reservations.php:126-135`) ni la saisie par l'équipe (`Reservations.php:98-110`) ne contrôlent la capacité, même pour avertir.
- **Correction :**
  - proposer une valeur au démarrage, par exemple le nombre de places des tables ;
  - afficher « Attention : 54 couverts sur 50 à 20:00 » quand l'équipe confirme ou saisit une réservation, sans bloquer.

**I4. Annulation par le client et refus par l'équipe : l'autre partie n'est pas prévenue.**
- **Ce qui se passe :**
  - quand le client annule (`Reservations.php:201-208`), aucun e-mail ni notification ne part vers l'équipe, qui découvre l'annulation seulement en rechargeant le carnet ;
  - quand l'équipe refuse ou annule (`Reservations.php:157-175`), le client n'est pas notifié sur son téléphone, alors qu'il l'est quand sa réservation est confirmée (`Reservations.php:138-141`).
- **Correction :** envoyer une notification à l'équipe quand le client annule (même chemin que `notifyTeam`), et une notification au client en cas de refus ou d'annulation (même chemin que `notifyReservation`).

**I5. Données personnelles des clients : gardées sans limite et utilisées pour un profil, alors que le formulaire promet le contraire.**
- **Ce qui se passe :**
  - le pied du formulaire dit « vos coordonnées servent seulement à cette réservation » (`form.html.twig:53`) ;
  - pourtant, le numéro sert à construire une fiche client avec venues, absences et étiquette « Client à risque » (`Reservations.php:339-373`, `ReservationController.php:269-282`) ;
  - le nom et le téléphone sont gardés sans limite de durée : aucune suppression ni anonymisation n'existe dans le code.
  
  La loi tunisienne sur les données personnelles (loi organique 2004-63, contrôlée par l'INPDP) demande d'informer la personne du but réel, de ne garder les données que le temps nécessaire, et de déclarer le traitement.
- **Correction :**
  - corriger le texte du formulaire : par exemple « votre nom et votre numéro servent à gérer vos réservations dans cet établissement ; ils sont effacés après X mois » ;
  - ajouter une anonymisation automatique des anciennes réservations, par exemple après 12 mois ;
  - pour le propriétaire, ajouter une note sur la déclaration à l'INPDP.

**I6. Spam du formulaire public : la protection est faible.**
- **Ce qui se passe :** la limite est de 30 demandes par heure et par adresse IP (`rate_limiter.yaml:30-33`) et de 3 demandes en attente par numéro (`Reservations.php:84-88`). Le numéro n'est jamais vérifié. En changeant de numéro, une seule personne peut envoyer 30 fausses demandes par heure, chacune avec un nom inventé, et autant avec d'autres adresses. Chaque demande envoie un e-mail et une notification au propriétaire et au gérant (`Reservations.php:567-590`). Il n'y a ni champ piège anti-robot ni plafond par café.
- **Correction :**
  - ajouter un champ caché anti-robot dans `form.html.twig` ;
  - ajouter un plafond de demandes en attente par café et par jour (par exemple 50) ;
  - regrouper les e-mails au-delà de quelques demandes par heure ;
  - plus tard : vérifier le numéro par un code WhatsApp ou SMS.

### À améliorer

| # | Ce qui se passe | Où | Correction |
|---|---|---|---|
| A1 | Deux demandes envoyées en même temps peuvent dépasser la capacité : le contrôle se fait sans verrou. | `Reservations.php:81-91` | Faire le contrôle et l'enregistrement dans une transaction avec un verrou sur le café. |
| A2 | Le QR code s'affiche dès l'envoi, même si la demande n'est pas confirmée, et l'accueil peut faire entrer le client (un avertissement s'affiche quand même). | `ReservationPageController.php:86`, `Reservations.php:183` | Montrer le QR code seulement après confirmation, ou exiger le gérant pour faire entrer sur une demande non confirmée. |
| A3 | Le bouton « Arrivé » du carnet ne vérifie pas le jour : on peut marquer arrivée une réservation de la semaine prochaine. | `Reservations.php:162`, `170-173` | Refuser ou avertir si la réservation n'est pas du jour, comme le fait déjà le scan (`Reservations.php:261-268`). |
| A4 | Pour chaque attribution de table, le code charge toutes les réservations de cette table depuis toujours. Ce sera de plus en plus lent. | `Reservations.php:453` | Ne charger que les réservations proches du créneau, à ±1 jour. |
| A5 | Les rappels sont manuels, visibles seulement par le gérant, et seulement dans les 3 heures qui précèdent. | `Reservations.php:383-389`, `ReservationController.php:32` | Notification au gérant « 3 rappels à envoyer » ; plus tard, envoi automatique. |
| A6 | Le client ne peut pas modifier sa réservation (heure, nombre de personnes). | `track.html.twig` | Ajouter « Modifier », qui renvoie la demande en « à confirmer ». |
| A7 | Une réservation confirmée dont l'heure est passée reste « Confirmée » si personne ne la marque. Le taux de « pas venu » est alors trop bas. | `ReservationController.php:145-159` | À la fin du service, lister « encore confirmées : arrivées ou pas venues ? ». |
| A8 | On ne peut pas réunir plusieurs tables pour un groupe, et il n'y a pas d'acompte. | `Reservations.php:448-450` | Permettre plusieurs tables ; noter un acompte au-delà de N personnes. |
| A9 | Si on réduit le nombre de tables, les réservations déjà posées sur une table retirée la gardent, sans alerte. | `TableController.php:107` | Avertir et lister les réservations à déplacer. |
| A10 | La page « heures complètes » est publique et sans limite d'appels. | `ReservationPageController.php:41-52` | Ajouter une limite légère par adresse IP. |
| A11 | Une demande sans réponse reste « en attente » jusqu'à l'heure de la réservation : le client peut attendre des jours. | `Reservations.php:405-415` | Relancer le gérant après 30 min ; prévenir le client si rien n'est fait la veille. |
| A12 | Aujourd'hui, les heures déjà passées sont proposées dans le formulaire. | `form.html.twig:32-33` | Griser les heures passées et celles à moins du délai minimal. |

---

## 4) Préconisations en 3 temps

**Tout de suite (avant de valider)**
1. Corriger C1 : ajouter `admit` aux actions ouvertes aux employés (`security.yaml:84`), avec un test « employé fait entrer par scan ».
2. Corriger I1 : retirer le lien de suivi et les messages du carnet envoyé aux employés.
3. Corriger le texte du formulaire sur les données personnelles (`form.html.twig:53`), pour qu'il dise la vérité.
4. À l'ouverture des réservations en ligne, demander au propriétaire de régler le nombre de couverts au plus (I3).

**Ce mois-ci**
5. Ajouter les horaires par jour, les jours fermés et une période « Ramadan » (I2).
6. Prévenir l'équipe quand le client annule, et le client quand sa demande est refusée (I4).
7. Ajouter le champ anti-robot et un plafond de demandes par café et par jour (I6).
8. Afficher un avertissement de capacité quand l'équipe confirme ou saisit une réservation (I3).
9. Contrôler le jour pour le bouton « Arrivé » et le QR code d'une demande non confirmée (A2, A3).

**Plus tard**
10. Anonymiser automatiquement les anciennes réservations et ajouter une page « mes données » (I5).
11. Envoyer les rappels automatiquement (WhatsApp Business ou SMS) et vérifier le numéro par un code (A5, I6).
12. Permettre au client de modifier sa réservation, réunir des tables pour les groupes, gérer un acompte (A6, A8).
13. Ajouter un bilan de fin de service « confirmées non marquées » pour fiabiliser le taux de « pas venu » (A7).
14. Améliorer les performances de l'attribution de table (A4).

---

## 5) Contrôles à faire à la main avant de valider

Faites-les sur un téléphone, avec un compte propriétaire et un compte **employé**.

1. **Réservation en ligne :** ouvrez la carte en ligne, cliquez sur « Réserver une table », envoyez une demande pour ce soir. Vous devez voir la page « en attente de confirmation ». Le propriétaire doit recevoir l'e-mail et la notification.
2. **Confirmation :** dans Mhasbi, le propriétaire confirme avec une table. Sur la page du client, vous devez voir « Réservation confirmée », la table et le QR code.
3. **Message :** envoyez la confirmation par WhatsApp. Vérifiez que le lien ouvre bien la page du client.
4. **Arrivée par un employé :** connectez-vous avec le compte **employé**, appuyez sur « Scanner une arrivée », scannez le QR code et validez. *Aujourd'hui, cela doit échouer (C1). Après correction, l'entrée doit passer.*
5. **QR code partagé :** pour un groupe de 4, faites entrer 2 personnes, puis 2. Un 5e scan doit répondre « Complet ».
6. **Même table :** essayez de réserver la même table au même moment pour un autre client. Le message « déjà réservée » doit s'afficher.
7. **Capacité :** réglez « couverts au plus » à 10, puis faites 2 demandes de 6 personnes à 20:00. La seconde doit être refusée et l'heure 20:00 grisée.
8. **Annulation par le client :** depuis la page du client, annulez. Vérifiez que la réservation passe à « Annulée » dans le carnet. *Notez que l'équipe n'a reçu aucun message (I4).*
9. **Après minuit :** réglez 18:00 à 01:00 et réservez à 00:30. La réservation doit apparaître le lendemain à 00:30, dans la soirée choisie.
10. **Jour fermé :** essayez de réserver un jour où vous êtes fermé. *Aujourd'hui, c'est accepté (I2) : à refuser à la main.*
11. **Délai :** essayez de réserver dans 10 minutes alors que le délai minimal est d'une heure. La demande doit être refusée.
12. **Abus :** envoyez 4 demandes avec le même numéro. La 4e doit être refusée.
13. **Séparation entre cafés :** avec un second café de test, vérifiez que vous ne voyez aucune réservation du premier.
14. **Droits de l'employé :** avec le compte employé, vérifiez que « Refuser », « Annuler », « Pas venu » et « Nouvelle réservation » n'apparaissent pas. *Vérifiez aussi qu'il ne peut pas ouvrir le lien du client pour l'annuler (I1).*
15. **Pas venu :** après l'heure d'une réservation, marquez « Pas venu ». La fiche client doit afficher « Client à risque ».
