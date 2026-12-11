#!/bin/sh
# Helyreállítási próba. Két mód:
#   verify    (alapértelmezett, nem romboló): mentés -> visszaállítás egy külön adatbázisba -> sorszámok összevetése
#   disaster  (romboló!): mentés -> az éles adatbázis séma törlése (adatvesztés szimulálása) -> visszaállítás
#             -> API és worker újraindítása -> füstpróba. Méri a helyreállítás idejét (RTO).
#             Csak CONFIRM=yes mellett fut, mert az adatokat ideiglenesen törli.
# Használat: sh scripts/restore-drill.sh [verify|disaster]
set -eu
DC=${DC:-docker compose}
MODE=${1:-verify}
log() { echo "[$(date -u +%H:%M:%S)] $*"; }
fail() { echo "FAIL: $*" >&2; exit 1; }

# SQL az stdin-ről, az adatbázis neve az első paraméter (a db konténerben futó psql)
sql() { db=$1; $DC exec -T db sh -c 'psql -U "$POSTGRES_USER" -d "$1" -Atq -v ON_ERROR_STOP=1' _ "$db"; }
maindb() { $DC exec -T db sh -c 'printf %s "$POSTGRES_DB"'; }
counts() { echo "SELECT (SELECT count(*) FROM targets) || ' ' || (SELECT count(*) FROM checks);" | sql "$1"; }

DB=$(maindb)

case "$MODE" in
  verify)
    log "1/5 az éles adatbázis sorszáma (mentés előtt): $(counts "$DB")"
    before=$(counts "$DB")
    log "2/5 mentés"
    f=$(sh scripts/backup.sh)
    log "3/5 visszaállítás a watchdog_restore nevű ideiglenes adatbázisba"
    printf 'DROP DATABASE IF EXISTS watchdog_restore;\nCREATE DATABASE watchdog_restore;\n' | sql postgres
    $DC exec -T db sh -c 'pg_restore -U "$POSTGRES_USER" -d watchdog_restore --no-owner' < "$f"
    restored=$(counts watchdog_restore)
    after=$(counts "$DB")
    log "4/5 sorszámok (targets checks): mentés előtt=$before, visszaállított=$restored, mentés után=$after"
    # A worker közben is ír, ezért a visszaállított checks-szám a két élő mérés közé kell essen.
    bt=${before% *}; bc=${before#* }; rt=${restored% *}; rc=${restored#* }; at=${after% *}; ac=${after#* }
    [ "$rt" -ge "$bt" ] && [ "$rt" -le "$at" ] || fail "a targets sorszám nem egyezik"
    [ "$rc" -ge "$bc" ] && [ "$rc" -le "$ac" ] || fail "a checks sorszám nem esik a várt tartományba"
    echo "SELECT version_num FROM alembic_version;" | sql watchdog_restore | grep -q . || fail "hiányzik az alembic_version"
    log "5/5 ideiglenes adatbázis törlése"
    echo "DROP DATABASE watchdog_restore;" | sql postgres
    log "OK: a mentés visszaállítható és tartalma egyezik ($f)"
    ;;

  disaster)
    [ "${CONFIRM:-}" = yes ] || fail "romboló mód: futtasd CONFIRM=yes sh scripts/restore-drill.sh disaster"
    log "1/7 API és worker leállítása (nincs írás a mentés alatt)"
    $DC stop api worker
    before=$(counts "$DB")
    log "2/7 sorszám (targets checks) az incidens előtt: $before"
    f=$(sh scripts/backup.sh)
    start=$(date +%s)
    log "3/7 INCIDENS: az adatbázis séma törlése (adatvesztés szimulálása)"
    printf 'DROP SCHEMA public CASCADE;\nCREATE SCHEMA public;\n' | sql "$DB"
    lost=$(counts "$DB" 2>/dev/null || echo "táblák nincsenek")
    log "   adatvesztés után: $lost"
    log "4/7 visszaállítás a mentésből: $f"
    $DC exec -T db sh -c 'pg_restore -U "$POSTGRES_USER" -d "$POSTGRES_DB" --no-owner' < "$f"
    after=$(counts "$DB")
    log "5/7 sorszám visszaállítás után: $after"
    [ "$before" = "$after" ] || fail "a visszaállított adat nem egyezik: előtte=$before utána=$after"
    log "6/7 API és worker újraindítása"
    $DC start api worker
    log "7/7 füstpróba"
    sh scripts/smoke.sh >/dev/null || fail "a füstpróba nem ment át"
    end=$(date +%s)
    log "OK: a rendszer helyreállt. RTO (incidens -> füstpróba) = $((end - start)) mp; RPO = 0 (a mentés az incidens előtt készült)"
    ;;

  *) fail "ismeretlen mód: $MODE (verify vagy disaster)";;
esac