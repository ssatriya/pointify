#!/usr/bin/env bash
# Usage: ./deploy.sh <image-tag>
set -euo pipefail

cd "$(dirname "$0")"
export TAG="${1:?usage: deploy.sh <image-tag>}"
umask 077

docker compose pull app

# Restore point taken before migrating. A failed dump aborts the deploy.
mkdir -p backups
dump="backups/pre-$TAG-$(date -u +%Y%m%dT%H%M%SZ).dump"
docker compose -f ../infra/compose.yaml exec -T postgres pg_dump -U postgres -Fc pointify > "$dump"
find backups -name '*.dump' -mtime +14 -delete

docker compose run --rm app php artisan migrate --force

# Recorded only now, so a failed deploy leaves the previous tag in place.
echo "TAG=$TAG" > .env
docker compose up -d --wait app
docker image prune -af --filter "until=336h" --filter "label=org.opencontainers.image.source=https://github.com/ssatriya/pointify"
