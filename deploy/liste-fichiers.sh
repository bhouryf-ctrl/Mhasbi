#!/bin/sh
# Liste des fichiers de l'application web avec leur empreinte, lue par push-sw.js : le téléphone sait ainsi quels fichiers
# ont changé et ne télécharge que ceux-là. À lancer sur le dossier construit : liste-fichiers.sh build/web
set -e
cd "$1"
rm -f fichiers.json
liste=$(find . -type f ! -name '*.br' ! -name '*.gz' ! -name '*.map' ! -name '*.symbols' ! -name '.*' \
    ! -name 'push-sw.js' ! -name 'flutter_service_worker.js' -print0 | LC_ALL=C sort -z | xargs -0 sha256sum)
version=$(printf '%s' "$liste" | sha256sum | cut -c1-16)
printf '%s\n' "$liste" | sed -E 's#^([0-9a-f]{64}) [ *]\./(.*)$#"\2":"\1"#' | paste -sd, - \
    | sed "s#.*#{\"version\":\"$version\",\"files\":{&}}#" > fichiers.json
