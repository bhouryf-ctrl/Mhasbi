#!/bin/sh
# Démarrage : base à jour, lecture des documents en tâche de fond, résumé du soir à 23 h 30, serveur web.
set -e
cd /app
# Adresse publique donnée par Render (liens du menu, QR code)
export PUBLIC_BASE_URL="${PUBLIC_BASE_URL:-${RENDER_EXTERNAL_URL:-http://localhost:8080}}"
export DEFAULT_URI="${DEFAULT_URI:-$PUBLIC_BASE_URL}"
# Sans valeur (ex. MAILER_DSN laissé vide), garder celle par défaut
[ -n "$MAILER_DSN" ] || export MAILER_DSN='null://null'
mkdir -p "${DOCUMENT_STORAGE_DIR:-/app/var/storage}"
php bin/console doctrine:migrations:migrate --no-interaction --allow-no-migration
php bin/console messenger:setup-transports --no-interaction || true

# Back-office de l'éditeur : compte administrateur quand ADMIN_EMAIL et ADMIN_PASSWORD sont renseignés
if [ -n "$ADMIN_EMAIL" ] && [ -n "$ADMIN_PASSWORD" ]; then
  php bin/console app:admin:create --email="$ADMIN_EMAIL" --password="$ADMIN_PASSWORD" --no-interaction || true
fi

# Café de démonstration (une seule fois) quand DEMO_PASSWORD est renseigné
if [ -n "$DEMO_PASSWORD" ]; then
  php bin/console app:demo:seed --if-missing --password="$DEMO_PASSWORD" --no-interaction || true
fi

# Deux établissements de démonstration avec une année complète (une seule fois, en tâche de fond car c'est long),
# même mot de passe que le café de démonstration : un café (7 salariés) et « Resto Démo » (14 salariés), dont les
# ventes viennent d'un historique importé depuis l'écran Analyses
if [ -n "$DEMO_PASSWORD" ]; then
  (
    php -d memory_limit=400M bin/console app:demo:year --if-missing --for=restodemo --type=restaurant --cafe="Resto Démo" --no-sales --password="$DEMO_PASSWORD" --no-interaction --quiet || true
    php -d memory_limit=400M bin/console app:demo:year --if-missing --for=oliviers --type=cafe --password="$DEMO_PASSWORD" --no-interaction --quiet || true
    # Démo complète pour une simulation de A à Z (une année + une journée en cours sur toutes les fonctions) :
    # demo@, demo.gerant@, demo.salarie@ (caisse), demo.serveur@, demo.cuisine@mhasbi.test
    php -d memory_limit=400M bin/console app:demo:complete --if-missing --for=demo --password="$DEMO_PASSWORD" --no-interaction --quiet || true
  ) &
fi

# Comptes de test, chacun avec son propre café de démonstration (une seule fois) :
# TEST_ACCOUNTS="salah:restaurant:motdepasse autre:cafe:motdepasse" → salah@, salah.gerant@, salah.salarie@mhasbi.test
# (l'activité est facultative : "autre:motdepasse" donne un café ; "salontest:salondethe:motdepasse" donne
# le salon de thé avec sa carte, ses postes et ses comptages par service)
# TEST_ACCOUNTS_RESET="salah" : recrée ces comptes avec des données à jour (dates d'hier et d'aujourd'hui) ;
# à retirer ensuite, sinon chaque redémarrage efface ce que le testeur a saisi.
for entry in $TEST_ACCOUNTS; do
  id=${entry%%:*}; rest=${entry#*:}; type=cafe
  case "$rest" in cafe:*|restaurant:*|salondethe:*) type=${rest%%:*}; rest=${rest#*:} ;; esac
  keep=--if-missing
  case " $TEST_ACCOUNTS_RESET " in *" $id "*) keep= ;; esac
  if [ "$type" = salondethe ]; then
    php bin/console app:demo:tearoom $keep --for="$id" --password="$rest" --no-interaction || true
  else
    php bin/console app:demo:seed $keep --for="$id" --type="$type" --password="$rest" --no-interaction || true
  fi
done

# Réglages de départ (comptage des ventes, planning par poste, produits par service) pour les
# établissements qui ne les ont pas encore ; sans effet sur ceux déjà à jour
php bin/console app:cafes:defaults --no-interaction || true

# Lecture des factures et tickets (redémarre toutes les heures pour libérer la mémoire)
(
  while true; do
    php bin/console messenger:consume async --time-limit=3600 --memory-limit=200M --quiet || sleep 5
  done
) &

# Résumé du soir (WhatsApp, e-mail, app) et rappels de réservation : chaque minute, envoi aux établissements dont l'heure réglée
# est atteinte ; une seule fois par jour et par établissement (journal des envois)
(
  while true; do
    php bin/console app:summary:send --due --quiet || true
    php bin/console app:reservations:remind --quiet || true
    sleep 60
  done
) &

exec frankenphp run --config /etc/frankenphp/Caddyfile
