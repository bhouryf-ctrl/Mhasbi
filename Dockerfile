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

# 2. Serveur
FROM dunglas/frankenphp:1-php8.3-bookworm
RUN install-php-extensions pdo_pgsql gd zip intl opcache \
    # Render interdit les capabilities de fichier : une copie du binaire les retire (on écoute sur 8080)
    && cp /usr/local/bin/frankenphp /tmp/frankenphp && mv /tmp/frankenphp /usr/local/bin/frankenphp \
    && chmod 755 /usr/local/bin/frankenphp
COPY --from=composer:2 /usr/bin/composer /usr/bin/composer
ENV APP_ENV=prod APP_DEBUG=0 COMPOSER_ALLOW_SUPERUSER=1 TZ=Africa/Tunis
WORKDIR /app
COPY backend/composer.json backend/composer.lock backend/symfony.lock ./
RUN composer install --no-dev --no-scripts --no-autoloader --prefer-dist --no-progress
COPY backend/ ./
RUN rm -rf public/app var/cache var/log \
    && composer dump-autoload --no-dev --classmap-authoritative \
    && php bin/console cache:warmup
COPY --from=flutter /src/build/web public/app
COPY deploy/Caddyfile /etc/frankenphp/Caddyfile
COPY deploy/start.sh /usr/local/bin/mhasbi-start
COPY deploy/php.ini /usr/local/etc/php/conf.d/mhasbi.ini
RUN chmod +x /usr/local/bin/mhasbi-start && chown -R www-data:www-data var
EXPOSE 8080
CMD ["mhasbi-start"]
