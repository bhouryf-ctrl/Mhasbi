# Mhasbi – gestion de stock pour cafés

Le stock d'un café tenu à jour sans saisie manuelle : les entrées viennent du scan des factures
fournisseurs, les sorties du scan du bordereau de caisse à la clôture.
Cahier des charges : [docs/cahier-des-charges.md](docs/cahier-des-charges.md).

## Contenu du dépôt

| Dossier | Contenu |
| --- | --- |
| `backend/` | Backend Symfony 7.4 (PHP 8.3) : API de l'application mobile, menu public QR, logique métier |
| `docs/` | Cahier des charges |

L'application mobile Flutter et le tableau de bord web viendront ensuite.

## Démarrer le backend

Prérequis : PHP 8.3, Composer, PostgreSQL 16, Redis (file de tâches).

```bash
cd backend
composer install
# Adapter DATABASE_URL et APP_SECRET dans .env.local
php bin/console doctrine:database:create
php bin/console doctrine:migrations:migrate
php bin/console app:cafe:create "Café du Port" gerant@example.com
php -S 127.0.0.1:8000 -t public
php bin/console messenger:consume async   # lecture des scans en tâche de fond
```

## Démonstration

Café de démonstration avec 14 jours d'historique, pour essayer le parcours complet avec l'application :

```bash
cd backend
php bin/console app:demo:seed
```

Choisir le mot de passe avec `--password=…` (en production : variable `DEMO_PASSWORD`).
Une version web autonome, sans serveur, se construit avec `demo-web/build.sh`.

## Tests

```bash
cd backend
php bin/console doctrine:database:create --env=test
php bin/console doctrine:migrations:migrate -n --env=test
php vendor/bin/phpunit
```

## Application mobile (Flutter)

Dossier `mobile/` : application Android, iOS et web du gérant, branchée sur l'API.
Elle couvre la connexion, l'accueil (ventes de la semaine et alertes), le stock (fiche produit, pertes, inventaire),
le scanner de factures et de clôtures (multipage), la vérification puis validation des documents, et la partie
gestion (compte de résultat, TVA, coût matière, charges, trésorerie, export comptable). Les réglages regroupent
le QR code de la carte et la méthode de valorisation du stock.

```bash
cd mobile
flutter test                                   # tests (mise en forme, connexion, session)
flutter run --dart-define=API_URL=http://10.0.2.2:8000   # émulateur Android, API locale
# Version web servie par le backend sur /app/ (même origine que l'API) :
flutter build web --base-href /app/ --no-web-resources-cdn && cp -r build/web ../backend/public/app
```

Logo : `mobile/assets/logo.svg` (fusion A + B : la caisse-agent dont le ticket dessine le M qui monte). Les autres pistes sont dans `mobile/assets/logo-pistes/`,
comparées dans `docs/logo-pistes.png`.

## Activités et inscription

Chaque établissement a une activité : café, restaurant, boulangerie-pâtisserie, épicerie, boutique ou autre.
À l'inscription (`POST /api/register`, ouverte depuis l'application, limitée à 5 par heure et par adresse IP),
l'application prépare le catalogue de départ du métier (`src/Service/Onboarding/StarterCatalog.php`) :
recettes pour la restauration, revente à l'unité pour l'épicerie, catalogue vide pour les boutiques.
En ligne de commande : `php bin/console app:cafe:create "Nom" email@exemple.tn --type=restaurant`.

## Commande express à table

Un QR code par table : le client scanne, choisit ses articles sur la carte et envoie sa commande depuis son téléphone,
sans application ni compte (`/menu/t/{jeton}`). La commande arrive dans l'écran « Commandes » de l'application, avec un plan
de salle qui allume les tables en attente. L'équipe la valide : ticket numéroté, vente du jour enregistrée et stock déduit par
les recettes (`src/Service/Orders/ExpressOrders.php`). Le gérant règle le nombre de tables, dessine le plan et imprime la planche
de QR codes dans Réglages > Tables et QR codes. Il peut y enregistrer l'emplacement du café : la commande n'est alors
acceptée qu'à moins de 50 m (position du téléphone, non gardée). Le client a 15 minutes après le scan pour envoyer sa commande
(jeton signé dans la page), et une commande non validée en 15 minutes expire. Le ticket porte la mention « Ticket non fiscal – bon de commande » tant que
Mhasbi n'est relié à aucune caisse homologuée (voir le cahier des charges).

Nom de marque : police Audiowide (SIL Open Font License), comparée aux autres pistes dans `docs/police-pistes.png`.

## Lecture automatique des factures et tickets

Photos and PDFs are read by Claude through the official Anthropic PHP SDK (`anthropic-ai/sdk`), in `backend/src/Service/Reading/ClaudeDocumentReader.php`:

- The pages (JPEG, PNG, WebP, PDF, several pages per document) are sent with a structured JSON schema. Claude returns the values and a confidence score from 0 to 1 for each one.
- Amounts come back in dinars and are converted to millimes. Any value with a confidence below 0.85 is flagged to the manager for checking.
- The SDK retries automatically (2 attempts) with a 3-minute timeout. If the model refuses a document, the server retries on a fallback model.
- When the service is down, the answer is incomplete or the photo cannot be read, the document still moves to "à vérifier" with its fields empty, so the manager types them in. A document is never blocked.

Sans clé, les photos sont lues sur notre propre serveur (`backend/reader/lire.py` : RapidOCR, Tesseract, puis des calculs), sans service extérieur ni coût par photo. Il faut `LOCAL_READER_PYTHON`, déjà donné par le `Dockerfile`. En local : `python3.11 -m venv lecture && lecture/bin/pip install --no-deps -r backend/reader/requirements.txt`, plus `tesseract-ocr-fra` et `poppler-utils`. Limites : pas d'arabe, pas de carte d'identité, écriture à la main non lue.

Factures écrites à la main : renseigner `HANDWRITING_API_KEY` (clé de l'API Claude réservée à cela). Une facture que notre serveur ne sait pas lire part alors à `HANDWRITING_MODEL` (`claude-haiku-5-5`) ; les autres et les tickets restent lus gratuitement. Cette clé n'allume ni Pastrami ni l'assistant du site.

Pour passer par Claude, renseigner `ANTHROPIC_API_KEY` dans `backend/.env.local` ou dans les secrets du serveur : elle l'emporte sur la lecture locale. `DOCUMENT_READER_MODEL` change le modèle (`claude-opus-5-5` par défaut). Sans clé ni lecteur local, la saisie se fait à la main.

Privacy: the photos are sent to Anthropic for reading. Mention this in the privacy policy.

The tests use a fake service and make no real calls.

## Équipe et planning

Gestion → Planning, ou l'API `/api/employees`, `/api/planning?week=AAAA-MM-JJ`, `/api/shifts` et `/api/planning/copy` :

- l'équipe, avec le poste et les heures prévues au contrat ;
- les services de la semaine, y compris ceux qui finissent après minuit ;
- le refus des chevauchements pour une même personne ;
- une alerte quand le contrat est dépassé ;
- la recopie de la semaine précédente ;
- le partage sur WhatsApp.

### Planning généré

- **Rules:** `GET/PUT /api/planning/rules` holds the shift templates (start, end, morning/afternoon/evening, staff needed for each weekday), the minimum rest between shifts, the weekly maximum and the rest days per week.
- **Situation:** each employee also has `children`, `livesFar`, `preferredShift` and `restDays`.
- **Generation:** `POST /api/planning/generate {month, dryRun?, replace?}` fills the month (from today for the current month). `PlanningGenerator` applies the hard rules first, then scores preferences and fairness, then repairs empty slots and swaps shifts to improve preferences. The response lists unfilled slots, unmet preferences and hours per person. Without `replace`, a month that already has shifts is refused (422).

## Comptes et résumé du soir

- **Roles:** owner, manager and employee (`AccountRole`, hierarchy in `security.yaml`). The owner manages accounts at `/api/accounts` and hands out a temporary password shown once. The manager can only turn employee accounts on or off. Employees can upload documents, count the cash once and read `/api/my-planning`.
- **Daily summary:** `GET /api/summary?date=` (sales, cash gaps and who counted, losses, invoices received, documents to check, tomorrow's team) with text ready to share. `bin/console app:summary:send` e-mails it to owners and managers who opted in; run it every evening from cron (`30 23 * * *`). Set `MAILER_DSN` and `MAILER_FROM` in `.env.local`.
- **Demo accounts:** `gerante@mhasbi.test` (manager) and `caisse@mhasbi.test` (employee), with the demo password.

## Paie

`/api/payroll?month=` lists each employee's salary for the month (the agreed salary until the manager confirms it), advances, payments and what is left to pay. Advances and final payments (`/api/salary-payments`) are stored as paid expenses in the Salaires category, so they show up in the month's expenses, results and treasury.

## Version ordinateur

The same Flutter app adapts to screens 900 px wide and up (`isWide` in `lib/ui/widgets.dart`): a side menu, a two-column dashboard, a planning grid, sortable tables, the document photo next to the verification fields (`WithPages`), drag-and-drop upload of photos and PDFs, and a direct ZIP download of the accounting export.

## Langues

The app is in French and Arabic (right to left), chosen on the login screen or in Settings and saved on the device (`lib/core/i18n.dart`). Interface text is written in French and goes through `tr('Texte {0}', [args])`; the Arabic table is `lib/core/ar.dart` (`python3 tool/check_ar.py` in `mobile/` lists texts missing a translation). Server responses stay in French and are translated by `trServer()` from `lib/core/ar_server.dart` (fixed texts, then patterns for messages with values). Numbers that must read left to right (signed amounts, time ranges) go through `ltr()`. The Noto Sans Arabic font is bundled in `assets/fonts/`.

## Assistant du site

Le site public (`backend/public/site`) a un assistant : `assistant.js` appelle `POST /api/site-chat` (`src/Service/Site/SiteAssistant.php`).
Il connaît les réponses vérifiées de `config/site/answers.json` et les prix des formules enregistrées en base ; il ne lit aucune donnée d'établissement et ne garde pas les conversations.
Il utilise le même modèle que Pastrami (`ANTHROPIC_API_KEY`, `PASTRAMI_MODEL`). Sans clé, en cas de panne ou après 400 questions dans la journée, il répond avec les réponses préparées.
Pour changer une réponse, modifier `answers.json`.

## Hors ligne et saisie vocale

`lib/core/offline.dart` and `Api`: every GET response is kept on the device (`shared_preferences`) and served when the server can't be reached; `postOrQueue` / `uploadOrQueue` keep expenses, losses and document photos on the device and send them, with the token of the account that entered them, as soon as the server answers again. A banner (`OfflineBanner`) shows the state.

`lib/core/voice_parser.dart` turns a sentence into a stock loss or a small expense, with rules (numbers, units, product names from the stock, keywords for reasons and expense categories), on the device. `VoiceEntryScreen` uses `speech_to_text` for dictation and lets the user check the proposal before saving.

## Hébergement (Render)

`render.yaml` describes the hosting on Render: a PostgreSQL database and one Docker service (`Dockerfile`). The image builds the Flutter web app (served under `/app/`) and runs the Symfony API with FrankenPHP (`deploy/Caddyfile`). `deploy/start.sh` applies the migrations, starts the document-reading worker (Doctrine queue, no Redis needed) and sends the evening summary at 23:30 (Tunis time).

To set the service up, create a Blueprint from the repository in Render, then fill in `ANTHROPIC_API_KEY` (document reading by Claude; without it, photos are read on the server itself) and, if needed, `MAILER_DSN` in the service's environment. The current file uses the free plan, which is fine for a trial but not for production. On that plan the service sleeps after 15 minutes idle, document photos are lost on every redeploy, and the free database expires after 30 days. For production, switch to the `starter` plan, mount a disk on `/var/data` and set `DOCUMENT_STORAGE_DIR=/var/data/storage`.

Test accounts: with `DEMO_PASSWORD` set, the demo café (`demo@`, `gerante@`, `caisse@mhasbi.test`) is created on first start. `TEST_ACCOUNTS="salah:restaurant:<password>"` gives each tester a separate demo business (`cafe` or `restaurant`; café when omitted), with three accounts: `salah@mhasbi.test` (owner), `salah.gerant@mhasbi.test` (manager) and `salah.salarie@mhasbi.test` (employee). Locally, run `bin/console app:demo:seed --for=salah --type=restaurant --password=…`. The data covers the previous month up to yesterday; to refresh a tester's data before a session, add their id to `TEST_ACCOUNTS_RESET` for one deploy, then remove it (otherwise each restart wipes what they entered).

The first account is created by signing up from the app (`/app/`).

## Démo en ligne

`demo-web/` builds the online demo: the real Flutter app, with a demo server that runs in the browser. Run `demo-web/build.sh` with the backend running and the demo café loaded (`bin/console app:demo:seed`). It produces `demo-web/build/`, ready to publish.

- **Data:** `record.mjs` records the demo café's API responses into `snapshot.js`.
- **Demo server:** `demo-api.js` intercepts `/api/*` calls, serves that data and keeps changes in memory for the visit (planning, invoice checking, photo uploads, expenses…).
- **Dates:** the app's clock is set to the recording date, so "today" matches the data.
