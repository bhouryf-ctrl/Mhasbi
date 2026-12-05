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

## Prototype

Interface web au format téléphone, branchée sur la vraie API, pour essayer le parcours complet
(facture → stock → clôture → chiffres → menu QR).

```bash
cd backend
php bin/console app:demo:seed        # café de démonstration avec 14 jours d'historique
php -S 127.0.0.1:8000 -t public
```

Ouvrir http://127.0.0.1:8000/prototype/ et se connecter avec `demo@mhasbi.test` / `demo-mhasbi-2026`.
Le service de lecture n'étant pas encore choisi, les lignes se saisissent à l'écran de vérification ;
tout le reste (contrôles, correspondances apprises, stock, valorisation) est réel.

Version autonome pour téléphone, sans serveur : `prototype-mobile/index.html`. Elle reprend les mêmes écrans
avec un backend simulé en JavaScript (`prototype-mobile/fake-backend.js`), qui applique les mêmes règles que le backend Symfony.

![Écrans du prototype](docs/prototype-ecrans-1.png)
![Écrans du prototype](docs/prototype-ecrans-2.png)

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

Nom de marque : police Audiowide (SIL Open Font License), comparée aux autres pistes dans `docs/police-pistes.png`.
