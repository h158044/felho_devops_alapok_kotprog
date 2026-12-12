#!/bin/sh
# SLI-k mérése a futó Prometheusból (make up-obs után). Kimenet: a docs/slo.md "Mért eredmények" táblázatának sorai.
# Használat: sh scripts/measure-slo.sh [ablak]      pl. sh scripts/measure-slo.sh 30m
#   Az ablak legfeljebb annyi lehet, ameddig a stack fut (különben a Prometheus kevesebb adatból számol).
#   LOAD=200 (kérések száma), PROM és BASE felülírható.
set -eu
PROM=${PROM:-http://localhost:9090}
BASE=${BASE:-http://localhost:8000}
W=${1:-${WINDOW:-30m}}
LOAD=${LOAD:-200}
fail() { echo "FAIL: $*" >&2; exit 1; }

curl -fsS "$BASE/readyz" >/dev/null || fail "az API nem érhető el: $BASE"
curl -fsS "$PROM/-/ready" >/dev/null || fail "a Prometheus nem érhető el: $PROM (make up-obs)"

echo "forgalom generálása: $LOAD kérés" >&2
i=0
while [ "$i" -lt "$LOAD" ]; do
  curl -fsS "$BASE/readyz" >/dev/null || true
  i=$((i + 1))
done
echo "várakozás a következő scrape-re (20 mp)" >&2
sleep 20

# Egy azonnali lekérdezés értéke (üres eredmény: "n/a")
q() {
  v=$(curl -fsS -G "$PROM/api/v1/query" --data-urlencode "query=$1" | sed -n 's/.*"value":\[[^,]*,"\([^"]*\)"\].*/\1/p')
  echo "${v:-n/a}"
}

SEL='job="watchdog-api",path!~"/metrics.*"'
avail=$(q "1 - ((sum(increase(http_requests_total{$SEL,status=~\"5..\"}[$W])) or vector(0)) / sum(increase(http_requests_total{$SEL}[$W])))")
p95=$(q "histogram_quantile(0.95, sum by (le) (increase(http_request_duration_seconds_bucket{$SEL}[$W])))")
fresh=$(q "avg_over_time(watchdog:freshness_ok[$W])")

pct() { [ "$1" = "n/a" ] && echo n/a || awk -v x="$1" 'BEGIN { printf "%.3f%%", x * 100 }'; }
ms() { [ "$1" = "n/a" ] && echo n/a || awk -v x="$1" 'BEGIN { printf "%.0f ms", x * 1000 }'; }
now=$(date -u +%Y-%m-%dT%H:%M:%SZ)

echo "| API sikeresség | $(pct "$avail") (SLO 99,5%) | $now, ablak: $W | Prometheus: 1 - 5xx/összes kérés, \`increase(...[$W])\` |"
echo "| API p95 | $(ms "$p95") (SLO < 500 ms) | $now, ablak: $W | Prometheus: \`histogram_quantile(0.95, ...[$W])\` |"
echo "| Frissesség | $(pct "$fresh") (SLO 99%) | $now, ablak: $W | Prometheus: \`avg_over_time(watchdog:freshness_ok[$W])\` |"