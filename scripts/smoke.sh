#!/bin/sh
# Füstpróba a futó helyi környezeten: életjel, bemeneti korlátok, célpont felvétele és az első ellenőrzés.
# Csak curl és POSIX shell kell. Használat: sh scripts/smoke.sh   (BASE és SMOKE_URL felülírható)
set -eu
BASE=${BASE:-http://localhost:8000}
URL=${SMOKE_URL:-https://example.com}
fail() { echo "FAIL: $*" >&2; exit 1; }
post_code() {
  curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/targets" -H 'content-type: application/json' -d "$1"
}

echo "== 1. várakozás az API-ra (/readyz, legfeljebb 60 mp)"
i=0
until curl -fsS "$BASE/readyz" >/dev/null 2>&1; do
  i=$((i + 1)); [ "$i" -ge 30 ] && fail "az API nem lett kész 60 másodperc alatt"; sleep 2
done
curl -fsS "$BASE/healthz"; echo
curl -fsS "$BASE/readyz"; echo

echo "== 2. érvénytelen bemenetek: 422 az elvárt"
[ "$(post_code '{"url":"https://example.com","interval_s":1}')" = 422 ] || fail "interval_s=1 nem lett elutasítva"
[ "$(post_code '{"url":"http://localhost:5432"}')" = 422 ] || fail "localhost nem lett elutasítva"
[ "$(post_code '{"url":"http://169.254.169.254/"}')" = 422 ] || fail "metadata-cím nem lett elutasítva"
[ "$(post_code '{"url":"http://redis:6379/"}')" = 422 ] || fail "belső szolgáltatásnév nem lett elutasítva"
echo "rendben"

echo "== 3. célpont felvétele: $URL"
resp=$(curl -fsS -X POST "$BASE/targets" -H 'content-type: application/json' -d "{\"url\":\"$URL\",\"interval_s\":10}")
echo "$resp"
id=$(echo "$resp" | sed -n 's/.*"id":\([0-9][0-9]*\).*/\1/p')
[ -n "$id" ] || fail "nincs azonosító a válaszban"

echo "== 4. várakozás az első ellenőrzésre (target $id, legfeljebb 60 mp)"
i=0
while :; do
  out=$(curl -fsS "$BASE/targets/$id/checks")
  [ "$out" != "[]" ] && break
  i=$((i + 1)); [ "$i" -ge 20 ] && fail "nem készült ellenőrzés 60 másodperc alatt (fut a worker?)"; sleep 3
done
echo "$out"
echo "OK: a teljes út működik (API -> Postgres -> Redis -> worker -> Postgres -> API)"