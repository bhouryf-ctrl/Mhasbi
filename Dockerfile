# Mhasbi en production : API Symfony + application web Flutter (servie sous /app/)
# avec FrankenPHP, et la lecture des documents en tâche de fond dans le même conteneur.

# 1. Application web Flutter
FROM debian:bookworm-slim AS flutter
RUN apt-get update && apt-get install -y --no-install-recommends git curl unzip xz-utils ca-certificates \
    && rm -rf /var/lib/apt/lists/*
ARG FLUTTER_VERSION=3.50.2
RUN git clone --depth 1 --branch ${FLUTTER_VERSION} https://github.com/flutter/flutter.git /opt/flutter
# En root, tar refuse de garder les propriétaires des archives du SDK Dart
ENV PATH="/opt/flutter/bin:${PATH}" TAR_OPTIONS=--no-same-owner
RUN flutter config --no-analytics && flutter precache --web
WORKDIR /src
COPY mobile/pubspec.yaml mobile/pubspec.lock ./
RUN flutter pub get
COPY mobile/ ./
RUN flutter build web --release --base-href /app/ --no-web-resources-cdn

# 2. Fichiers de l'application compressés d'avance : le serveur les envoie tels quels, sans les recompresser à chaque visite
FROM debian:bookworm-slim AS web
RUN apt-get update && apt-get install -y --no-install-recommends brotli && rm -rf /var/lib/apt/lists/*
COPY --from=flutter /src/build/web /web
# Empreinte de chaque fichier : le téléphone ne télécharge que ce qui a changé (mobile/web/push-sw.js)
COPY deploy/liste-fichiers.sh /usr/local/bin/liste-fichiers
RUN liste-fichiers /web
RUN find /web -type f -size +1k \( -name '*.js' -o -name '*.wasm' -o -name '*.ttf' -o -name '*.otf' -o -name '*.json' -o -name '*.html' \) -print0 \
    | xargs -0 -P 2 -I{} sh -c 'brotli -q 11 -k "$1" && gzip -9 -k "$1"' _ {}

# 3. Serveur
FROM dunglas/frankenphp:1-php8.3-bookworm
RUN install-php-extensions pdo_pgsql gd zip intl opcache \
    # Render interdit les capabilities de fichier : une copie du binaire les retire (on écoute sur 8080)
    && cp /usr/local/bin/frankenphp /tmp/frankenphp && mv /tmp/frankenphp /usr/local/bin/frankenphp \
    && chmod 755 /usr/local/bin/frankenphp
# Lecture des factures et des tickets sur ce serveur, sans service extérieur (backend/reader)
COPY backend/reader/requirements.txt /tmp/lecture.txt
RUN apt-get update && apt-get install -y --no-install-recommends python3 python3-venv tesseract-ocr tesseract-ocr-fra poppler-utils libglib2.0-0 \
    && python3 -m venv /opt/lecture && /opt/lecture/bin/pip install --no-cache-dir --no-deps -r /tmp/lecture.txt \
    && rm -rf /var/lib/apt/lists/* /tmp/lecture.txt
ENV LOCAL_READER_PYTHON=/opt/lecture/bin/python
COPY --from=composer:2 /usr/bin/composer /usr/bin/composer
ENV APP_ENV=prod APP_DEBUG=0 COMPOSER_ALLOW_SUPERUSER=1 TZ=Africa/Tunis
WORKDIR /app
COPY backend/composer.json backend/composer.lock backend/symfony.lock ./
RUN composer install --no-dev --no-scripts --no-autoloader --prefer-dist --no-progress
COPY backend/ ./
RUN rm -rf public/app var/cache var/log \
    && composer dump-autoload --no-dev --classmap-authoritative \
    && php bin/console cache:warmup
# Essai de lecture : si elle ne marche pas dans cette image, la construction s'arrête et la version en ligne reste
RUN echo '{"type":"invoice","pages":["resources/demo/facture-TS-2618.jpg"]}' | $LOCAL_READER_PYTHON reader/lire.py | grep -q '133090'
COPY --from=web /web public/app
COPY deploy/Caddyfile /etc/frankenphp/Caddyfile
COPY deploy/start.sh /usr/local/bin/mhasbi-start
COPY deploy/php.ini /usr/local/etc/php/conf.d/mhasbi.ini
RUN chmod +x /usr/local/bin/mhasbi-start && chown -R www-data:www-data var
EXPOSE 8080
CMD ["mhasbi-start"]
