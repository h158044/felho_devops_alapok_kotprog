#!/bin/sh
# Repository-higiénia ellenőrzés (make check-repo): hivatkozott fájlok léteznek, nincs titok verziókövetve, nincs :latest.
set -u
rc=0
bad() { echo "HIBA: $*"; rc=1; }

# 1. A README és a docs/ Markdown-fájljaiban hivatkozott helyi fájlok léteznek
for md in README.md docs/*.md docs/adr/*.md; do
  [ -f "$md" ] || continue
  dir=$(dirname "$md")
  grep -o '\](\([^)#]*\))' "$md" | sed 's/^](//; s/)$//' | while read -r link; do
    case "$link" in http*|mailto:*|"") continue;; esac
    [ -e "$dir/$link" ] || [ -e "$link" ] || echo "HIBA: $md hivatkozik a nem létező '$link' fájlra"
  done
done > /tmp/check-repo.$$
if [ -s /tmp/check-repo.$$ ]; then cat /tmp/check-repo.$$; rc=1; fi
rm -f /tmp/check-repo.$$

# 2. Kötelező fájlok
for f in README.md Makefile docker-compose.yml .env.example requirements.txt requirements-dev.txt \
         docs/architecture.md docs/slo.md docs/runbook-recovery.md docs/security.md REPORT.md \
         scripts/smoke.sh scripts/backup.sh scripts/restore-drill.sh \
         observability/prometheus.yml observability/rules.yml observability/grafana/dashboards/watchdog.json; do
  [ -f "$f" ] || bad "hiányzik: $f"
done
[ -s REPORT.md ] || bad "a REPORT.md üres (AI-használat dokumentációja)"

# 3. Titok nincs verziókövetve
if command -v git >/dev/null 2>&1 && [ -d .git ]; then
  git ls-files --error-unmatch .env >/dev/null 2>&1 && bad ".env verziókövetés alatt áll"
  git ls-files | grep -E '\.(pem|key)$|^backups/' && bad "kulcs vagy mentésfájl van verziókövetve"
fi

# 4. Nincs lebegő image-címke
grep -nE 'image:.*:latest|FROM .*:latest' docker-compose*.yml deploy/chart/templates/*.yaml services/api/Dockerfile 2>/dev/null \
  && bad "':latest' címke használata"

[ "$rc" -eq 0 ] && echo "check-repo: rendben"
exit "$rc"