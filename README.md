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

## Tests

```bash
cd backend
php bin/console doctrine:database:create --env=test
php bin/console doctrine:migrations:migrate -n --env=test
php vendor/bin/phpunit
```
