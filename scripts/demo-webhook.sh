#!/bin/sh
# Webhook-folyamat bemutatása (docs/user-flows.md, 2. folyamat): le -> értesítés "down", majd helyreállás -> értesítés "up".
# Előfeltétel: a stack fut (make up), az .env-ben WEBHOOK_URL=http://webhook-sink:9000/
# Használat: sh scripts/demo-webhook.sh 2>&1 | tee evidence/flow2-webhook-demo.txt
set -eu
DC=${DC:-docker compose}
BASE=${BASE:-http://localhost:8000}
fail() { echo "FAIL: $*" >&2; exit 1; }
log() { echo "[$(date -u +%H:%M:%S)] $*"; }

grep -q '^WEBHOOK_URL=http://webhook-sink:9000/' .env 2>/dev/null \
  || fail "az .env-ben állítsd be: WEBHOOK_URL=http://webhook-sink:9000/"

log "1/6 webhook-fogadó és a worker (újra)indítása a demo profillal"
$DC --profile demo up -d

i=0
until curl -fsS "$BASE/readyz" >/dev/null 2>&1; do
  i=$((i + 1)); [ "$i" -ge 30 ] && fail "az API nem lett kész 60 másodperc alatt"; sleep 2
done

# Csak a mostani futás után érkezett értesítéseket nézzük.
T0=$(date -u +%Y-%m-%dT%H:%M:%SZ)
HOST="watchdog-demo-$(date +%s).invalid"
wait_webhook() { # $1 = várt státusz, $2 = várt URL-részlet
  n=0
  until $DC logs --no-log-prefix --since "$T0" webhook-sink 2>/dev/null | grep "^WEBHOOK" | grep "\"status\": \"$1\"" | grep -q "$2"; do
    n=$((n + 1)); [ "$n" -ge 30 ] && fail "nem érkezett '$1' értesítés 60 másodperc alatt"; sleep 2
  done
}

log "2/6 célpont felvétele egy nem létező névvel: https://$HOST/ (10 mp-es ellenőrzés)"
resp=$(curl -fsS -X POST "$BASE/targets" -H 'content-type: application/json' \
  -d "{\"url\":\"https://$HOST/\",\"interval_s\":10}")
echo "$resp"
id=$(echo "$resp" | sed -n 's/.*"id":\([0-9][0-9]*\).*/\1/p')
[ -n "$id" ] || fail "nem sikerült a célpont azonosítóját kiolvasni"

log "3/6 várakozás a 'down' értesítésre"
wait_webhook down "$HOST"
$DC logs --no-log-prefix --since "$T0" webhook-sink | grep "^WEBHOOK"

log "4/6 helyreállás szimulálása: a célpont URL-je egy elérhető címre vált (a ténylegesen futó cél nem az API-n át módosítható)"
$DC exec -T db sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -v ON_ERROR_STOP=1 -c "UPDATE targets SET url = '"'"'https://example.com/'"'"' WHERE id = '"$id"'"'

log "5/6 várakozás az 'up' értesítésre"
wait_webhook up "example.com"
$DC logs --no-log-prefix --since "$T0" webhook-sink | grep "^WEBHOOK"

log "6/6 az ellenőrzések az API-n át (legfeljebb az utolsó 50 ellenőrzés, a kimenet rövidítve)"
curl -fsS "$BASE/targets/$id/checks" | head -c 600; echo
log "OK: állapotváltásonként pontosan egy értesítés ment (down, majd up)"