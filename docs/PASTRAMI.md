# Pastrami, le guide de Mhasbi

Pastrami est une boule safran souriante, coiffée d'une chéchia. Il attend à côté de la barre du bas (ordinateur et
tablette) ou au bout de l'en-tête (téléphone, pages avec une barre d'action).
Il répond en derja tunisienne (lettres latines ou arabes) et en français. Il emmène l'utilisateur
au bon écran (« Wassalni lghadi »), montre le bouton à utiliser (« Warrini win ») et lance des
visites guidées. Il ne fait jamais rien à la place de l'utilisateur : il ne fait que lire et guider.

## Où sont les pièces

| Pièce | Fichier |
| --- | --- |
| Carte de l'application (23 écrans, 10 visites) | `backend/config/pastrami/platform_map.json` |
| Prompt système | `backend/config/pastrami/system_prompt.md` |
| Conversation, outils, quota | `backend/src/Service/Pastrami/Pastrami.php` |
| Réponses sans modèle (mode hors service, réponses rapides) | `backend/src/Service/Pastrami/LocalGuide.php` |
| Filtre par rôle et par formule | `backend/src/Service/Pastrami/PlatformMap.php` |
| Indicateurs lisibles | `backend/src/Service/Pastrami/Indicators.php` |
| API | `backend/src/Controller/Api/PastramiController.php` |
| Tables (conversations, questions sans réponse) | migration `Version20261226090000` (réversible) |
| Boule, conversation, surbrillance, visites | `mobile/lib/ui/pastrami.dart` |
| Repères de guidage | `GuideTarget('…')` et `ActionCard(guideId: '…')` dans les écrans |

## API

- `GET /api/pastrami` : état (actif ou hors service), questions restantes aujourd'hui, historique, accueil, visites, écrans ouverts au compte.
- `POST /api/pastrami/chat` `{message, screen, lang}` : une réponse `{text, actions, local, remaining}`. 8 messages par minute au plus.
- `DELETE /api/pastrami/history` : efface la conversation de l'utilisateur.
- `GET /api/pastrami/questions` : questions sans réponse (propriétaire seulement).

Les actions renvoyées : `open` (ouvrir un écran), `show` (montrer un élément), `tour` (visite guidée), `replies` (réponses rapides).

## Outils du modèle (lecture et navigation seulement)

`ouvrir_ecran`, `montrer_element`, `lancer_visite`, `lire_indicateurs`, `chercher_dans_app`, `proposer_reponses`.
Chaque identifiant d'écran ou d'élément est vérifié par le serveur : un écran inventé, verrouillé
ou interdit au rôle est refusé et le modèle doit se corriger.

## Rôles et formules

- Employé : seulement ses écrans (commandes, comptage, fin de service si le propriétaire l'a ouverte, photo de clôture, son planning, ses demandes). Aucun chiffre d'argent.
- Gérant : pas de salaires ; l'argent seulement si le propriétaire le permet.
- Propriétaire : tout. Un écran hors formule est présenté comme verrouillé, avec la formule qui l'ouvre.
- Disponible dans toutes les formules. 50 questions au modèle par établissement et par jour (réglable) ; au-delà, réponses tirées de la carte.

## Repères de guidage (35)

catalog.new, count.services, count.validate, day.close, day.summary, expenses.add, expenses.recurring,
expenses.voice, handover.count, handover.service, handover.validate, home.close, home.receive,
leak.filters, leak.heatmap, leak.reliability, leak.team, leak.top, orders.pending, orders.plan,
planning.share, purchase.send, scan.kind, scan.photos, scan.send, settings.language, settings.team,
settings.theme, stock.handover, stock.inventory, stock.loss, stock.voice, suppliers.new, tables.qr,
treasury.movement.

Un test Flutter (`mobile/test/pastrami_map_test.dart`) vérifie que chaque repère de la carte est posé
dans l'application et que chaque écran de la carte s'ouvre depuis le menu.

## Visites guidées

Première journée, Compter les ventes, Fin de service, Fermer la caisse, Recevoir une livraison,
Faire un inventaire, Lire le contrôle anti-fuite, Faire le planning, Pointer l'équipe,
Comprendre le bilan du mois.

## Réglages

- « Pastrami propose de l'aide » (sur l'appareil) : un point sur la boule quand l'écran ouvert a une visite pas encore vue.
- « Questions sans réponse » (propriétaire) : ce que l'équipe a demandé et que Pastrami n'a pas su expliquer.

## Variables d'environnement (Render)

| Variable | Obligatoire | Valeur |
| --- | --- | --- |
| `ANTHROPIC_API_KEY` | oui, pour le vrai Pastrami | la clé de l'API Claude (déjà utilisée pour lire les photos) |
| `PASTRAMI_MODEL` | non | par défaut `claude-haiku-5-5` |
| `PASTRAMI_DAILY_QUOTA` | non | par défaut `50` |

Sans clé, Pastrami reste visible en mode « hors service » : il répond avec la carte de l'application
(bons écrans, bons boutons, visites), sans le modèle.

## Limites connues

- Pas de vrai flux mot à mot : la réponse arrive d'un coup, puis s'écrit à l'écran petit à petit.
- Pas de micro dans la conversation pour l'instant (le micro existe déjà pour les pertes et dépenses).
- En mode hors service, les noms d'écrans restent en français dans les réponses en arabe.
