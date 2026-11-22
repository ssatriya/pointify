#!/usr/bin/env bash
# ============================================
# Pointify PostgreSQL backup -> Cloudflare R2 (restic)
#
# Creates a compressed pg_dump, uploads it to an
# encrypted, deduplicated restic repository, then
# applies a retention policy.
#
# Usage:
#   pointify-pg-backup.sh            # dump, upload, prune
#   pointify-pg-backup.sh --verify   # restic check --read-data
#
# Config:  /etc/pointify-backup.env   (mode 600, root only)
# Dumps:   /var/backups/pointify/
#
# Run via the systemd timer, or manually with:
#   sudo /usr/local/bin/pointify-pg-backup.sh
# ============================================

set -euo pipefail

APP_DIR="/var/www/pointify"
BACKUP_DIR="/var/backups/pointify"
CONFIG_FILE="/etc/pointify-backup.env"
LOCAL_RETENTION_DAYS=14
TAG="pointify-db"

log() { echo "[$(date -u '+%Y-%m-%dT%H:%M:%SZ')] $*"; }
die() { log "FATAL: $*"; exit 1; }

# --- Configuration -------------------------------------------------------
[ -r "$CONFIG_FILE" ] || die "Missing or unreadable $CONFIG_FILE"
# shellcheck disable=SC1090
source "$CONFIG_FILE"

: "${RESTIC_REPOSITORY:?RESTIC_REPOSITORY is not set in $CONFIG_FILE}"
: "${RESTIC_PASSWORD:?RESTIC_PASSWORD is not set in $CONFIG_FILE}"
: "${AWS_ACCESS_KEY_ID:?AWS_ACCESS_KEY_ID is not set in $CONFIG_FILE}"
: "${AWS_SECRET_ACCESS_KEY:?AWS_SECRET_ACCESS_KEY is not set in $CONFIG_FILE}"

command -v restic >/dev/null 2>&1 || die "restic is not installed"
command -v pg_dump >/dev/null 2>&1 || die "pg_dump is not installed"
[ -r "$APP_DIR/.env" ] || die "Missing $APP_DIR/.env"

# --- Verify mode ---------------------------------------------------------
# Reads every byte back from R2 and checks it against the recorded hashes.
# Run this monthly; it is too slow for the daily timer.
if [ "${1:-}" = "--verify" ]; then
    log "Verifying repository integrity, reading all data from R2..."
    restic check --read-data
    log "Repository verified OK"
    exit 0
fi

# --- Read database credentials ------------------------------------------
# The deploy pipeline rewrites .env from a secret on every push, so this file
# is the authoritative source of credentials. Parsed with grep rather than
# `source` because .env holds quoted values and ${VAR} interpolation that
# bash would not evaluate the same way Laravel does.
get_env() {
    grep -E "^$1=" "$APP_DIR/.env" | head -n1 | cut -d= -f2- | tr -d "\"'"
}

DB_HOST_VAL="$(get_env DB_HOST)"
DB_PORT_VAL="$(get_env DB_PORT)"
DB_NAME="$(get_env DB_DATABASE)"
DB_USER="$(get_env DB_USERNAME)"
DB_PASS="$(get_env DB_PASSWORD)"

[ -n "$DB_NAME" ] || die "DB_DATABASE not found in $APP_DIR/.env"

mkdir -p "$BACKUP_DIR"
chmod 700 "$BACKUP_DIR"

# --- Create the dump -----------------------------------------------------
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
DUMP_FILE="$BACKUP_DIR/pointify-$STAMP.dump"

log "Dumping database '$DB_NAME' as '$DB_USER'..."
PGPASSWORD="$DB_PASS" pg_dump \
    --host="${DB_HOST_VAL:-127.0.0.1}" \
    --port="${DB_PORT_VAL:-5432}" \
    --username="$DB_USER" \
    --dbname="$DB_NAME" \
    --format=custom \
    --compress=9 \
    --no-owner \
    --no-acl \
    --file="$DUMP_FILE"

# A truncated dump is worse than no dump: it looks like a backup until you
# need it. Fail loudly instead.
[ -s "$DUMP_FILE" ] || die "Dump file is empty"
log "Dump written: $DUMP_FILE ($(du -h "$DUMP_FILE" | cut -f1))"

# --- Upload --------------------------------------------------------------
log "Uploading to restic repository..."
restic backup "$DUMP_FILE" --tag "$TAG" --quiet

log "Applying retention policy (7 daily / 4 weekly / 6 monthly)..."
restic forget --tag "$TAG" \
    --keep-daily 7 \
    --keep-weekly 4 \
    --keep-monthly 6 \
    --prune \
    --quiet

# --- Prune local copies --------------------------------------------------
# Deliberately runs AFTER the upload. Restic snapshots are immutable, so a
# dump must exist in at least one snapshot before it disappears from disk --
# otherwise --keep-monthly has nothing older than the local retention window
# to keep and long-term history silently never exists.
find "$BACKUP_DIR" -name 'pointify-*.dump' -type f -mtime "+$LOCAL_RETENTION_DAYS" -delete

log "Backup complete. Most recent snapshots:"
restic snapshots --tag "$TAG" | tail -5