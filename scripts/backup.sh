#!/bin/sh
# Logikai mentés a Compose-os Postgresről (pg_dump, egyedi formátum). Kimenet: a mentésfájl útvonala (stdout).
# Használat: sh scripts/backup.sh        (BACKUP_DIR és DC felülírható)
set -eu
DC=${DC:-docker compose}
DIR=${BACKUP_DIR:-backups}
mkdir -p "$DIR"
f="$DIR/watchdog-$(date -u +%Y%m%dT%H%M%SZ).dump"
# A POSTGRES_USER / POSTGRES_DB a db konténer saját környezetéből jön, jelszó nem kerül a parancssorba.
$DC exec -T db sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Fc' > "$f"
if [ ! -s "$f" ]; then rm -f "$f"; echo "FAIL: üres mentés" >&2; exit 1; fi
echo "mentés kész: $f ($(wc -c < "$f") bájt)" >&2
echo "$f"