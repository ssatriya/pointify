# syntax=docker/dockerfile:1

FROM dunglas/frankenphp:1-php8.3-bookworm AS base
RUN install-php-extensions bcmath gd intl opcache pcntl pdo_pgsql zip
WORKDIR /app

# PHP dependencies
FROM base AS vendor
RUN apt-get update && apt-get install -y --no-install-recommends unzip && rm -rf /var/lib/apt/lists/*
COPY --from=composer:2 /usr/bin/composer /usr/bin/composer
COPY composer.json composer.lock ./
RUN composer install --no-dev --no-interaction --no-scripts --no-autoloader --prefer-dist
COPY . .
RUN mkdir -p bootstrap/cache storage/framework/cache/data storage/framework/sessions storage/framework/views storage/logs \
    && composer dump-autoload --no-dev --optimize

# Frontend assets. Needs PHP as well: the Wayfinder Vite plugin runs Artisan.
FROM vendor AS assets
COPY --from=node:24-bookworm-slim /usr/local/bin/node /usr/local/bin/node
COPY --from=node:24-bookworm-slim /usr/local/lib/node_modules /usr/local/lib/node_modules
RUN ln -s ../lib/node_modules/npm/bin/npm-cli.js /usr/local/bin/npm && npm install -g pnpm@10
# Without this APP_ENV defaults to production, which forces APP_URL (localhost
# here) into every Wayfinder route. The grep fails the build if that happens.
RUN pnpm install --frozen-lockfile \
    && APP_ENV=build pnpm run build \
    && ! grep -rqE "url: ['\"\`](https?:)?//" resources/js/routes resources/js/actions

FROM base AS app
LABEL org.opencontainers.image.source="https://github.com/ssatriya/pointify"
RUN cp "$PHP_INI_DIR/php.ini-production" "$PHP_INI_DIR/php.ini"
COPY docker/php.ini "$PHP_INI_DIR/conf.d/zz-app.ini"
COPY --from=vendor /app /app
COPY --from=assets /app/public/build /app/public/build
COPY --chmod=755 docker/start.sh /usr/local/bin/start-app
RUN rm -rf public/storage \
    && ln -s /app/storage/app/public public/storage \
    && mkdir -p storage/app/public storage/app/private \
    && chown -R www-data:www-data storage bootstrap/cache /data /config
ENV SERVER_NAME=:8080
USER www-data
EXPOSE 8080
HEALTHCHECK --interval=10s --timeout=3s --start-period=30s --retries=3 CMD curl -fsS http://127.0.0.1:8080/up || exit 1
CMD ["start-app"]
