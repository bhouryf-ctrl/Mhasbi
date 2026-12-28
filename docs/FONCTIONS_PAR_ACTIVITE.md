# Mhasbi : les fonctions par activité et les formules

Ce document sert à composer les formules (packs) selon le type de commerce.
Les formules se modifient dans le back-office (Formules → cocher les fonctions de chaque formule).
On peut aussi ouvrir ou fermer une fonction pour un seul établissement, mais jamais ouvrir une fonction qui n'existe pas pour son activité (voir la partie 2).

## 1. Les formules aujourd'hui

| Fonction | Essentiel | Pro | Premium |
|---|:-:|:-:|:-:|
| Stock, factures, fournisseurs, articles et prix, tableau de bord (toujours ouverts) | ✔ | ✔ | ✔ |
| Carte en ligne (QR code) | ✔ | ✔ | ✔ |
| Bon de commande | ✔ | ✔ | ✔ |
| Export comptable | ✔ | ✔ | ✔ |
| Comptage des ventes | ✔ | ✔ | ✔ |
| Lecture des photos (factures et tickets) |  | ✔ | ✔ |
| Lecture du ticket de caisse | café et salon de thé | ✔ | ✔ |
| Restants et casse |  | ✔ | ✔ |
| Trésorerie et charges |  | ✔ | ✔ |
| Comptabilité générale |  | sauf café et salon de thé | ✔ |
| Analyses des ventes |  | ✔ | ✔ |
| Tables et commandes par QR code |  | ✔ | ✔ |
| Caisse (tickets) | salon de thé, boulangerie et boutique | ✔ | ✔ |
| Réservations |  | ✔ | ✔ |
| Contrôle anti-fuite |  | ✔ | ✔ |
| Résumé du soir sur WhatsApp |  | ✔ | ✔ |
| Partenaires et remises |  | ✔ | ✔ |
| Planning et présence | café et salon de thé | café et salon de thé | ✔ |
| Paie |  |  | ✔ |
| Anti-fuite par équipe et alertes |  |  | ✔ |

Une formule peut ouvrir une fonction en plus à certaines activités, ou la retirer (back-office, formule, « Caisse en plus pour », « Comptabilité absente pour »).
Les cafés et salons de thé déjà clients du Pro le 28 décembre 2026 y gardent la comptabilité tant qu'ils restent en Pro (`cafe.kept_features`).
La formule dit ce qui est payé ; l'activité dit ce qui existe. Une fonction s'affiche si les deux sont d'accord.

### Quand la formule ou l'essai se termine

| Période | Écrans de base (stock, factures, clôtures, tableau de bord) | Autres fonctions |
|---|---|---|
| Pendant 15 jours | Ouverts, saisie possible | Fermées |
| Ensuite | Consultation seule | Fermées |

Le propriétaire peut toujours payer une formule, et chacun gérer son compte. Rien n'est effacé : tout rouvre dès le paiement confirmé.

### Le mode de vente : un seul à la fois

Le propriétaire choisit dans **Réglages → Mode de vente** comment les ventes sont enregistrées :

1. **Comptage des ventes** : sans caisse, on compte les articles vendus à la fin de chaque service. C'est le mode le plus simple (Essentiel).
2. **Tables et QR code** : le client commande depuis sa table, l'équipe valide et encaisse (Pro et Premium ; café, salon de thé et restaurant seulement).
3. **Caisse** : le serveur saisit chaque vente (ticket, espèces ou carte, monnaie à rendre) (Pro et Premium ; dès l'Essentiel pour un salon de thé, une boulangerie ou une boutique).
4. **J'ai déjà une caisse** : l'établissement garde sa caisse à part. On compte les ventes dans Mhasbi, puis on photographie le ticket final de la caisse ; Mhasbi compare les deux, article par article. Les ventes restent celles du comptage, au besoin corrigées d'après le ticket : elles ne comptent qu'une fois. Un ticket sans détail, ou un total écrit à la main, suffit pour comparer les totaux (dès l'Essentiel). Un long ticket se prend en plusieurs photos (15 au plus), qui se recouvrent de deux ou trois lignes ; Mhasbi compare la somme des lignes au total imprimé et demande la photo du morceau qui manque.

Pour un café ou un salon de thé, le comptage reçoit aussi le **compteur de la machine à café** (dès l'Essentiel) :
cafés sortis − offerts, ratés et bus par l'équipe − cappuccinos, directs et doubles = express. Ce chiffre, trouvé par différence,
est comparé aux express cochés : l'écart montre les cafés sortis sans être cochés. Les cafés non vendus sortent du stock comme une perte connue.
Le relevé n'est proposé que si rien n'est déjà passé par la caisse ou les tables ce jour-là.

Les autres modes disparaissent du menu. Tant qu'aucun mode n'est choisi, tout reste visible comme avant.
Dans tous les cas, les ventes font baisser le stock par les recettes et servent au contrôle anti-fuite.

## 2. Les fonctions selon l'activité

✔ = la fonction existe pour cette activité · – = elle n'existe pas

Tableau validé le 25 décembre 2026. La règle est écrite à un seul endroit du code : `Feature::existsFor()`
(`backend/src/Enum/Feature.php`). Si ce tableau change, changer aussi cette règle, et l'inverse.

| Fonction | Café | Salon de thé | Restaurant | Boulangerie | Épicerie | Boutique | Autre |
|---|:-:|:-:|:-:|:-:|:-:|:-:|:-:|
| **Réservations** | – | ✔ | ✔ | – | – | – | – |
| **Tables et commandes par QR code** | ✔ | ✔ | ✔ | – | – | – | – |
| **Restants et casse** (changement de service) | ✔ | ✔ | ✔ | ✔ | – | – | – |
| Comptage des ventes | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ |
| Caisse (tickets) | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ |
| Carte en ligne | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ |
| Bon de commande | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ |
| Lecture des photos | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ |
| Lecture du ticket de caisse | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ |
| Trésorerie et charges | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ |
| Comptabilité générale | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ |
| Analyses des ventes | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ |
| Export comptable | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ |
| Contrôle anti-fuite | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ |
| Anti-fuite par équipe et alertes | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ |
| Résumé du soir sur WhatsApp | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ |
| Partenaires et remises | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ |
| Planning et présence | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ |
| Paie | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ | ✔ |

Une fonction qui n'existe pas pour l'activité est **absente**, pas verrouillée : ni menu, ni recherche, ni guide,
ni Pastrami, ni abonnement, ni carte en ligne. Son adresse directe est refusée par le serveur
(« Les réservations ne sont pas proposées pour votre activité. »), sans conseiller une autre formule.
Les données déjà enregistrées (réservations, tables) restent dans la base.

### Les mots de chaque activité

Les mots (carte ou produits, serveur ou vendeur, exemples, catégories suggérées) viennent d'un seul lexique :
`backend/src/Service/Trade/Lexicon.php`. Les écrans, les exports, le guide et Pastrami le lisent.
Les catégories suggérées ne sont que des suggestions : rien n'est renommé ni effacé dans un établissement existant.

### Changer l'activité d'un établissement

Dans le back-office, fiche de l'établissement. Avant de confirmer, l'écran montre ce qui s'ouvre, ce qui se ferme,
le nouveau prix et les réservations à venir. Le changement ne touche ni les articles, ni les ventes, ni la formule payée.

### Avant la mise en ligne : qui est touché ?

`php bin/console app:activity-impact` compte les établissements touchés et liste les réservations à venir des
activités sans réservations. La commande lit seulement, elle ne modifie rien.
Ajouter `--contacts` pour voir le nom et le téléphone des clients qui ont réservé.

### Mode de vente conseillé

| Activité | Mode conseillé | Pourquoi |
|---|---|---|
| Café, salon de thé | Comptage (petit café) ou Tables et QR code | Beaucoup de petites ventes ; le comptage remplace la feuille à cocher |
| Restaurant, fast-food | Tables et QR code (salle) ou Caisse (fast-food) | Commandes par table, ou vente au comptoir |
| Boulangerie, pâtisserie | Caisse | Vente au comptoir, beaucoup de clients |
| Épicerie, supérette | Caisse | Beaucoup d'articles différents, vente au comptoir |
| Boutique | Caisse | Vente au comptoir |

## 3. Fonctions à ajouter plus tard (propositions)

Ajoutées depuis la première version de ce document : réservations, écran des commandes en cuisine, gâteaux sur commande,
production du jour et crédit client. Celles-ci n'existent pas encore :

| Activité | Fonction proposée | Ce qu'elle ferait | Formule conseillée |
|---|---|---|---|
| Épicerie | Lecture des codes-barres | Le téléphone lit le code-barres pour vendre ou recevoir un produit | Option Pro |
| Boutique | Tailles et couleurs | Un même article en plusieurs tailles ou couleurs, chacune avec son stock | Option Pro |
| Boutique | Retours et échanges | Ticket de retour, avoir, remise en stock | Option Pro |

## 4. Formules par activité (en place depuis décembre 2026)

Prix TTC au mois et par établissement ; l'année coûte 10 mois. Modifiables dans le back-office (« Formules et paiement »).

| Activité | Essentiel | Pro | Premium |
|---|---|---|---|
| Café | 29 DT | 59 DT | 99 DT |
| Salon de thé | 29 DT | 69 DT | 109 DT |
| Restaurant | pas proposé | 79 DT | 129 DT |
| Boulangerie | 29 DT | 59 DT | 99 DT |
| Épicerie, boutique, autre (prix général) | 29 DT | 69 DT | 99 DT |

Photos lues automatiquement : 100 par mois en Pro, 200 en Premium et pendant l'essai. Au-delà, le document se remplit à la main.

L'Essentiel d'un café lit aussi le ticket final de sa caisse, sans les factures : 35 tickets par mois, comptés à part.
Un ticket pris en trois photos au plus compte pour un. C'est la formule du café qui a déjà sa caisse : il compte ses ventes
dans Mhasbi et les vérifie avec son ticket, sans commande dans l'application.
