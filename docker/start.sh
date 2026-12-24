#!/bin/sh
set -e

# Cached at start, not at build time, because the config depends on runtime env.
php artisan optimize

exec frankenphp run --config /etc/frankenphp/Caddyfile
