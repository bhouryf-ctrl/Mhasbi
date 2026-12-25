# Évaluation de la partie « Réservations » de Mhasbi — 2e passage, après corrections

Date : 24 décembre 2026. Lecture du code seulement : aucun fichier de code n'a été modifié.

Ce qui a été relu : le service (`backend/src/Service/Reservations/Reservations.php`), les contrôleurs (`backend/src/Controller/Api/ReservationController.php`, `backend/src/Controller/ReservationPageController.php`), l'entité `Reservation`, les réglages dans `Cafe.php`, les accès (`security.yaml`), la commande des rappels (`backend/src/Command/SendReservationRemindersCommand.php`) et son lancement (`deploy/start.sh`), les pages du client (`templates/reservations/form.html.twig` et `track.html.twig`), le plan de salle (`TableController.php`), les écrans mobiles (`reservations_screen.dart`, `reservation_checkin.dart`) et les tests.

Tests lancés : `php bin/phpunit --filter ReservationTest` → **8 tests réussis, 142 vérifications** (avant : 6 tests, 111 vérifications). La ligne « Not Found » affichée pendant les tests est normale : un test vérifie justement qu'un autre café reçoit « introuvable ».

---

## 1) Note

| | Note |
|---|---|
| Ancienne note (1er passage) | **6,5 / 10** |
| **Nouvelle note** | **7,5 / 10** |

**Avis : validable après une petite correction.**

Beaucoup de choses ont été bien corrigées : l'employé de l'accueil peut enfin faire entrer les clients par scan (et un test le vérifie), le lien du client n'est plus donné aux employés, il y a des jours fermés, des horaires de Ramadan, un avertissement de couverts, des tables réunies, une modification par le client, des rappels automatiques et l'effacement des données après 12 mois.

Mais les nouveautés ont amené de nouveaux défauts. Le plus grave : **quand un client modifie sur sa page une réservation d'après minuit, elle part au jour suivant sans qu'il le voie** (N1). C'est fréquent avec les soirées du Ramadan. Il faut le corriger avant de valider. Sept autres défauts « importants » sont à corriger vite (N2 à N8).

---

## 2) Les points du 1er rapport : où en est-on ?

| Point | Sujet | État | Ce qui a été vérifié |
|---|---|---|---|
| **C1** | L'employé ne pouvait pas faire entrer un client avec le QR code | ✅ **Corrigé** | `security.yaml:84` ouvre `admit` aux employés. Test : `ReservationTest.php:136-141` (un compte « accueil » fait entrer une personne). |
| **I1** | L'employé pouvait annuler par le lien du client | ✅ **Corrigé** (reste un risque, voir N6) | Le lien et les messages ne sont donnés qu'au gérant (`ReservationController.php:403-410`). |
| **I2** | Pas de jours fermés, pas d'horaires de Ramadan | 🟡 **Corrigé en grande partie** | Jours de repos, dates fermées, horaires du Ramadan (`Reservations.php:706-718`), refus côté serveur (`Reservations.php:67-71`) et formulaire qui affiche « Fermé ce jour-là » (`form.html.twig:66-81`). **Restent** : pas d'horaires différents selon le jour ; dates du Ramadan écrites en dur jusqu'en 2028 et impossibles à décaler d'un jour (N11) ; erreurs après minuit (N1, N9, N10). |
| **I3** | Limite de couverts désactivée par défaut, pas d'alerte pour l'équipe | 🟡 **Corrigé en partie** | Alerte « 54 couverts sur 50 » à la confirmation, à la saisie et à la modification (`Reservations.php:736-750`, `ReservationController.php:176, 187, 197`). Bouton « Mettre N (les places de vos tables) » dans les réglages (`reservations_screen.dart:840-846`). **Reste** : la valeur par défaut vaut toujours 0, donc « pas de limite » en ligne tant que le propriétaire n'ouvre pas les réglages (`Cafe.php:174`). |
| **I4** | L'autre partie n'était pas prévenue d'une annulation ou d'un refus | ✅ **Corrigé** | Notification à l'équipe quand le client annule (`Reservations.php:231-236`) ou change (`Reservations.php:279-283`) ; notification au client en cas de refus ou d'annulation (`Reservations.php:191-197`), s'il a accepté les notifications. |
| **I5** | Données personnelles : texte faux, conservation sans limite | ✅ **Corrigé en grande partie** | Texte du formulaire juste (`form.html.twig:55`). Nom, numéro et remarque effacés après 12 mois (`Reservations.php:756-763`). **Restent** : les e-mails envoyés à l'équipe gardent le numéro ; les abonnements aux notifications des anciennes réservations ne sont pas supprimés ; pas de note sur la déclaration à l'INPDP. |
| **I6** | Spam du formulaire public | 🟡 **Corrigé en partie, avec un nouveau risque** | Champ piège (`form.html.twig:26`, `ReservationPageController.php:73-76`) et plafond de 50 demandes en attente par café et par 24 h (`Reservations.php:95-100`). **Mais** ce plafond permet de bloquer toute la réservation en ligne d'un café (N5). Toujours un e-mail par demande. |
| A1 | Deux demandes en même temps peuvent dépasser la capacité | ❌ Pas corrigé | `Reservations.php:87` : contrôle sans verrou. |
| A2 | QR code affiché et entrée possible avant confirmation | ❌ Pas corrigé | `ReservationPageController.php:95`, `Reservations.php:206`, `ReservationController.php:264`. |
| A3 | « Arrivé » possible pour une réservation d'un autre jour | 🟡 **Corrigé en partie** | Le bouton du carnet est limité à ±12 h (`Reservations.php:182`). L'entrée par scan (`admit`) n'a pas cette limite (seulement un avertissement). Et la règle des 12 h crée un nouveau problème (N2). |
| A4 | Attribution de table : charge toutes les réservations de la table depuis toujours | ❌ Pas corrigé | `Reservations.php:616`. |
| A5 | Rappels manuels seulement | 🟡 **Corrigé en partie** | Rappels automatiques environ 3 h avant (`Reservations.php:293-315`, `deploy/start.sh:65-71`). Mais ils ne partent que si le client a accepté les notifications ou si un modèle WhatsApp est réglé : pour une réservation prise au téléphone, en pratique, rien ne part (N8). |
| A6 | Le client ne peut pas modifier sa réservation | 🟡 **Fait, mais avec des défauts** | `Reservations.php:243-284`, `track.html.twig:91-113`. Voir N1, N6, N7. |
| A7 | Réservations confirmées passées jamais marquées | ❌ **Pas corrigé, et plus grave** | Toujours pas de liste de fin de service. En plus, après 12 h, on ne peut même plus marquer « Pas venu » (N2). |
| A8 | Pas de tables réunies, pas d'acompte | 🟡 **Corrigé en partie** | Jusqu'à 6 tables réunies (`Reservations.php:557-603`). Pas d'acompte. Défauts : N3, N4, N13, N14. |
| A9 | Tables retirées : réservations gardées sans alerte | ❌ Pas corrigé | `TableController.php:105-108`. |
| A10 | Page « heures complètes » sans limite d'appels | ❌ Pas corrigé | `ReservationPageController.php:41-57`. |
| A11 | Demande sans réponse : pas de relance | ❌ Pas corrigé | Toujours refusée d'office seulement à l'heure (`Reservations.php:512-523`). |
| A12 | Heures déjà passées proposées aujourd'hui | ❌ Pas corrigé | `ReservationPageController.php:35` et `54` ne retirent pas les heures passées. |

**Bilan : 4 points corrigés (C1, I1, I4, I5), 7 corrigés en partie, 7 pas corrigés.**

---

## 3) Nouveaux problèmes, par gravité

### Critique

**N1. Le client modifie une réservation d'après minuit : elle part au jour suivant.**
- **Ce qui se passe :** une réservation pour la soirée du samedi à 00:30 (horaires 18:00 → 01:00) est enregistrée « dimanche 00:30 ». C'est juste. Sur la page du client, le formulaire « Changer » est rempli avec cette date enregistrée : dimanche, 00:30 (`track.html.twig:95-96`). Le serveur applique de nouveau la règle « après minuit = lendemain » (`Reservations.php:259`) : la réservation devient **lundi 00:30**. Même si le client ne change que le nombre de personnes. Vérifié par calcul : « 2027-01-03 00:30 » renvoyé tel quel donne « 2027-01-04 00:30 ». De plus, le contrôle « jour fermé » est fait sur le mauvais jour (`Reservations.php:257`).
- **Pourquoi c'est grave :** pendant le Ramadan, les soirées vont souvent jusqu'à 1 h ou 2 h. Le client arrive le bon soir, mais sa réservation est pour le lendemain, et l'équipe l'a peut-être déjà confirmée sur ce mauvais jour.
- **Correction :** dans le formulaire du client, afficher la date **du service** (la veille pour une heure d'après minuit), comme le formulaire de demande. Ou bien, dans `changeByCustomer`, ne pas décaler si l'heure envoyée est déjà la date enregistrée. Ajouter un test : réservation à 00:30, changement du seul nombre de personnes, la date ne doit pas bouger.

### Important

**N2. Après 12 heures, on ne peut plus marquer « Pas venu ».**
- **Ce qui se passe :** la nouvelle règle refuse « Arrivé » et « Pas venu » si l'heure est à plus de 12 h, **avant comme après** (`Reservations.php:182`, avec `abs(...)`). Un gérant qui fait ses comptes le lendemain à midi pour une réservation de 20:00 reçoit un refus. La réservation reste « Confirmée » pour toujours : le taux de « pas venu » et la fiche « Client à risque » sont faux.
- **Correction :** ne bloquer que l'avance (réservation dans plus de 12 h), pas le retard. Mieux : une liste « Réservations d'hier encore confirmées : arrivées ou pas venues ? » (point A7).

**N3. Une simple modification par l'équipe retire les tables réunies.**
- **Ce qui se passe :** l'écran de modification n'envoie que la table principale (`reservations_screen.dart:533`). Le serveur appelle `assign()`, qui efface les autres tables (`Reservations.php:133` et `630`). Exemple : « Table 4 + Table 5 » pour 10 personnes ; le gérant corrige la remarque « anniversaire » ; la table 5 est libérée sans message et peut être donnée à un autre client.
- **Correction :** dans `update()`, garder les tables réunies si la table principale ne change pas, et les revérifier si l'heure change. Côté mobile, envoyer `tableIds`. Ajouter un test.

**N4. Les tables réunies ne sont pas montrées comme réservées sur le plan de salle des serveurs.**
- **Ce qui se passe :** l'écran Réservations les montre bien (`Reservations.php:543`). Mais le plan de salle des commandes, que voient les serveurs, ne regarde que la table principale (`TableController.php:250-256`, `getDiningTable()->getId()`). Un serveur peut installer des clients de passage sur la table 5, alors qu'elle doit être réunie à la table 4 dans 20 minutes.
- **Correction :** dans `nextReservations()`, parcourir `getTableIds()`, comme `heldTables()`.

**N5. Le plafond de 50 demandes par jour permet de bloquer la réservation en ligne d'un café.**
- **Ce qui se passe :** au-delà de 50 demandes en attente reçues en 24 h, **toutes** les nouvelles demandes sont refusées (`Reservations.php:95-100`). La limite par adresse est de 30 par heure (`rate_limiter.yaml:30-33`). Avec deux adresses, ou en deux heures, une personne mal intentionnée envoie 50 fausses demandes (numéros inventés) et plus aucun vrai client ne peut réserver en ligne pendant 24 h. Le propriétaire doit refuser les 50 une par une. Le champ piège n'arrête pas un robot qui envoie directement le JSON.
- **Correction :** quand le plafond est atteint, continuer à accepter les demandes mais arrêter les e-mails et notifications, ou demander une vérification (code par SMS ou WhatsApp). Ajouter dans l'application un bouton « Refuser toutes les demandes de cette vague ».

**N6. Le lien envoyé au client sert aussi à annuler et à modifier, et on invite le client à le transférer.**
- **Ce qui se passe :** le message de confirmation dit : « vos invités qui arrivent après vous peuvent montrer ce même message » (`ReservationController.php:441`). Ce lien ouvre la page qui permet d'annuler et de modifier toute la réservation (`ReservationPageController.php:130-146` et `183-197`). Chaque invité peut donc annuler la table du groupe, ou la passer de 4 à 12 personnes. Il n'y a pas de limite au nombre de modifications : chaque modification envoie une notification à l'équipe. Pendant ce temps, la réservation repasse « à confirmer » et perd sa table.
- **Correction :** donner deux liens : un « lien invité » qui montre seulement le QR code, et le lien de gestion pour le client. Ou demander les 4 derniers chiffres du téléphone pour annuler ou modifier. Limiter à 3 modifications par réservation.

**N7. Une réservation confirmée que le client modifie peut être perdue.**
- **Ce qui se passe :** même pour un changement minime (4 → 5 personnes, ou aucune vraie modification), la réservation repasse « à confirmer », **perd sa table** (`Reservations.php:274-276`) et l'équipe ne reçoit qu'une notification (pas d'e-mail, `Reservations.php:281`). Si personne ne confirme à temps, elle est refusée d'office à l'heure, avec le motif « Demande non confirmée à temps » (`Reservations.php:512-519`). Le client, qui avait une réservation confirmée, la perd.
- **Correction :** si rien ne change, ne rien faire. Si seule une petite chose change et qu'il reste de la place, garder « Confirmée » et la table (la table reste valable si elle a assez de places). Sinon, garder l'ancienne réservation confirmée tant que l'équipe n'a pas répondu à la nouvelle demande. Envoyer aussi un e-mail.

**N8. Rappels automatiques : en pratique, souvent jamais envoyés ; parfois envoyés deux fois.**
- **Jamais :** le rappel part seulement si le client a accepté les notifications sur sa page, ou si le modèle `WHATSAPP_TEMPLATE_RAPPEL` est réglé (`Reservations.php:301-306`). Une réservation prise au téléphone n'a pas d'abonnement aux notifications, et un modèle WhatsApp demande un compte WhatsApp Business validé par Meta. Rien ne part alors, et la liste manuelle n'est vue que par le gérant (`ReservationController.php:32`), sans aucune alerte.
- **Pas renvoyé après un changement par l'équipe :** si le gérant déplace une réservation déjà rappelée (de 20:00 à demain 21:00), aucun nouveau rappel ne part, et « le client a confirmé sa venue » reste affiché (`Reservations.php:125-136` n'appelle pas `resetReminder()`, contrairement à `Reservations.php:277`).
- **Deux fois :** la commande n'a pas de verrou, et elle enregistre « rappel envoyé » seulement à la fin, pour toutes les réservations du café (`Reservations.php:299-312`). Si deux serveurs tournent en même temps (pendant une mise à jour sur Render, ou avec deux instances), le client reçoit deux rappels. De même si le gérant envoie le rappel à la main au moment où la commande tourne.
- **Trop d'essais :** en cas d'échec (numéro WhatsApp refusé, notification refusée), la commande réessaie chaque minute pendant 3 h, soit jusqu'à 180 envois ratés.
- **Correction :** marquer « rappel envoyé » **avant** l'envoi, avec une requête `UPDATE … WHERE remindedAt IS NULL` qui réserve la ligne ; utiliser le verrou de Symfony (`LockableTrait`) dans la commande ; compter les essais et s'arrêter après 3 ; appeler `resetReminder()` dans `update()` quand l'heure change ; envoyer au gérant une notification « 3 rappels à envoyer à la main ».

### À améliorer

| # | Ce qui se passe | Où | Correction proposée |
|---|---|---|---|
| N9 | Avertissement « normalement fermé ce jour-là » faux après minuit : il regarde le jour enregistré (dimanche) au lieu du jour du service (samedi). Un café fermé le dimanche reçoit l'alerte pour chaque réservation du samedi après minuit. | `Reservations.php:740` | Calculer le jour du service (la veille si l'heure est avant l'ouverture et que le service passe minuit). |
| N10 | Pendant le Ramadan, « complet » est mal calculé pour les heures d'après minuit : le calcul utilise les horaires normaux et non ceux du Ramadan. Le serveur refuse ensuite la demande, mais le client voyait l'heure libre. | `Reservations.php:418-423` | Utiliser `hoursFor($cafe, $day)` dans `fullTimes()`. |
| N11 | Dates du Ramadan écrites en dur, de 2024 à 2028 seulement. Après 2028, les horaires du Ramadan sont ignorés sans message. Le début réel dépend de l'annonce du Mufti (souvent un jour d'écart) : le propriétaire ne peut pas décaler la date. | `TunisianCalendar.php:20-26`, `Reservations.php:712-713` | Laisser le propriétaire régler les dates de début et de fin (proposées par défaut). Afficher un avertissement si l'année n'est pas connue. Si seule l'heure d'ouverture du Ramadan est réglée, sans l'heure de fermeture, elle est ignorée sans message (`Reservations.php:713`). |
| N12 | Pas d'horaires différents selon le jour (par exemple vendredi et samedi jusqu'à 1 h). | `Cafe.php:174` | Une plage horaire par jour de la semaine. |
| N13 | Le même identifiant de table envoyé deux fois compte deux fois les places : 8 personnes acceptées sur une table de 4. (Par l'API seulement : l'écran mobile ne le permet pas.) | `Reservations.php:571-590` | Retirer les doublons (`array_unique`) avant de compter les places. |
| N14 | Tables réunies choisies dans un ordre différent par deux personnes en même temps : la base peut bloquer l'une des deux (erreur 500 au lieu d'un message clair). | `Reservations.php:581-585` | Verrouiller les tables toujours dans le même ordre (trier par identifiant). |
| N15 | La modification par le client marche même quand la réservation en ligne est fermée, et pour une réservation prise par l'équipe (avec les règles du site). | `ReservationPageController.php:130-140` | Appeler `open()` comme pour la demande ; pour une réservation prise par l'équipe, proposer seulement « appelez l'établissement ». |
| N16 | Le scan (`admit`) laisse toujours entrer sur une réservation d'un autre jour ou pas confirmée ; seul un avertissement s'affiche. | `Reservations.php:204-221` | Demander une confirmation du gérant hors du jour, ou pour une demande pas confirmée. |
| N17 | L'effacement des données tourne à chaque ouverture du carnet (une requête de mise à jour à chaque fois). | `Reservations.php:514` | Le lancer une fois par nuit, avec la commande des rappels. |

---

## 4) Ce qui reste à faire, par ordre de priorité

**Avant de valider (rapide)**
1. **N1** : ne plus décaler d'un jour une réservation d'après minuit modifiée par le client. Ajouter un test.
2. **N2** : permettre « Pas venu » après l'heure, sans limite de 12 h dans ce sens.
3. **N3** : ne plus effacer les tables réunies quand l'équipe modifie une réservation.
4. **N4** : montrer les tables réunies comme réservées sur le plan de salle des serveurs.

**Ce mois-ci**
5. **N7** : ne pas faire perdre la table ni le statut « Confirmée » pour une petite modification ; ne rien faire si rien ne change.
6. **N6** : un lien « invité » sans bouton annuler ou modifier ; limiter le nombre de modifications.
7. **N5** : un plafond par café qui ne bloque pas les vrais clients ; refus groupé des demandes douteuses.
8. **N8** : rappels sans doublon (réserver la ligne avant l'envoi, verrou), 3 essais au plus, nouveau rappel quand l'équipe change l'heure, alerte au gérant quand un rappel doit partir à la main.
9. **I3** : demander le nombre de couverts au plus dès l'ouverture de la réservation en ligne (ne plus laisser 0 par défaut).
10. **A7** : liste de fin de service « encore confirmées : arrivées ou pas venues ? ».

**Plus tard**
11. **N9, N10, N11, N12** : horaires par jour, dates du Ramadan réglables, calculs justes après minuit partout.
12. **A1** : verrou sur le café pour le contrôle de capacité.
13. **A2, N16** : QR code et entrée seulement après confirmation, ou avec l'accord du gérant.
14. **A11, A12** : relancer le gérant pour une demande sans réponse ; retirer les heures passées du formulaire.
15. **A4, A9, A10, N13, N14, N15, N17** : performances, tables retirées, limite d'appels de la page publique, petits contrôles.
16. Acompte pour les grands groupes (reste de A8) ; suppression des abonnements aux notifications avec les données effacées (reste de I5).

---

## 5) Contrôles à faire à la main

1. **Après minuit (N1)** : horaires 18:00 → 01:00. Réservez en ligne samedi à 00:30. Sur la page du client, changez seulement le nombre de personnes. *Aujourd'hui, la réservation passe au lundi 00:30. Après correction : toujours dimanche 00:30 (soirée du samedi).*
2. **Pas venu le lendemain (N2)** : laissez une réservation de 20:00 « Confirmée », puis le lendemain à 10:00, marquez « Pas venu ». *Aujourd'hui : refusé.*
3. **Tables réunies (N3, N4)** : réunissez Table 4 + Table 5, puis modifiez seulement la remarque. *Aujourd'hui, la table 5 disparaît.* Vérifiez aussi sur le plan de salle des serveurs que la table 5 apparaît comme réservée.
4. **Employé à l'accueil (C1)** : avec un compte employé, scannez le QR code et faites entrer 2 personnes sur 4. Ça doit marcher.
5. **Rappel** : avec un client qui a accepté les notifications, confirmez une réservation dans 2 h. La notification de rappel doit arriver une seule fois.
6. **Jour fermé et Ramadan** : fermez le lundi et une date d'Aïd ; ces jours doivent afficher « Fermé ce jour-là ». Réglez les horaires du Ramadan et choisissez un jour du Ramadan 2027 (8 février – 9 mars) : les heures proposées doivent changer.
7. **Modification par le client (N7)** : sur une réservation confirmée avec table, changez 4 → 5 personnes. Notez qu'elle repasse « à confirmer », sans table.
