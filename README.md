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
