# Helyreállítási runbook

Hibák felismerése és elhárítása a helyi (Compose) környezetben. A parancsokat a repository gyökerében futtasd.

Első lépés minden hibánál:

```bash
make ps
docker compose logs --tail=100 api worker db redis
```

<a id="api-nem-elerheto"></a>
## API nem elérhető

1. `curl -i http://localhost:8000/healthz` és `.../readyz`.
2. Ha a konténer leállt: `docker compose up -d api`.
3. Ha a `migrate` hibázott: `docker compose logs migrate`, a hiba javítása után `make up`.
4. Ellenőrzés: `make smoke`.

<a id="worker-nem-fut"></a>
## Worker nem fut

1. `docker compose logs --tail=100 worker`
2. `docker compose restart worker`
3. Ellenőrzés: a naplóban `checked target=...` sorok jelennek meg.

A kiesés alatt kimaradt ellenőrzések nem pótlódnak egyenként: a worker célpontonként egyet ütemez újra.

<a id="api-hibaarany-nagy"></a>
## Magas API hibaarány

1. `docker compose logs api | grep -iE "error|exception"`
2. Ha a `/readyz` hibás, az adatbázist vizsgáld: `docker compose logs db`, majd `docker compose up -d db`.
3. Ha a hiba egy új verzióval jelent meg, állj vissza az előzőre (lásd lent).

<a id="ellenorzesek-keses"></a>
## Késő ellenőrzések vagy növekvő sor

1. `docker compose logs redis worker`
2. Ha a Redis leállt: `docker compose up -d redis`. A worker magától újracsatlakozik.
3. Ha a sor nő, adj hozzá workert. Compose-ban ehhez előbb vedd ki a worker `ports` bejegyzését (a 9100-as port ütközne),
   majd `docker compose up -d --scale worker=2`.

## Adatvesztés vagy sérült adatbázis

Mentés készítése (rendszeresen, kézzel; a fájlok a `backups/` mappába kerülnek):

```bash
make backup
```

Visszaállítás egy meglévő mentésből. **Törli a jelenlegi adatokat.**

```bash
f=backups/<mentésfájl>.dump
docker compose stop api worker
docker compose exec -T db sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "DROP SCHEMA public CASCADE; CREATE SCHEMA public;"'
docker compose exec -T db sh -c 'pg_restore -U "$POSTGRES_USER" -d "$POSTGRES_DB" --no-owner' < "$f"
docker compose start api worker
make smoke
```

A mentés óta keletkezett adat elvész (RPO = az utolsó mentés óta eltelt idő).

## Verzió visszaállítása (Argo CD)

A kívánt állapot a Gitben van, ezért a visszaállítás is ott történik:

```bash
git log --oneline -- deploy/chart/ci-values/
git revert <a verziót emelő commit>
git push
```

A dev és staging automatikusan szinkronizál, a prod kézi Sync-et igényel.
Az adatbázissémát ez nem állítja vissza; az Alembic `downgrade` jelenleg a táblákat törli, ezért sémaváltozás visszavonásához mentésből kell visszaállítani (lásd fent).

## Kipróbálás

| Parancs | Mit bizonyít |
|---|---|
| `make restore-drill` | a mentés visszaállítható egy külön adatbázisba (nem romboló) |
| `make restore-drill-disaster` | séma törlése, visszaállítás, füstpróba, mért RTO (romboló) |

```bash
mkdir -p evidence
make restore-drill-disaster 2>&1 | tee evidence/flow3-restore-disaster.txt
```

A próba közvetlenül az incidens előtt készít mentést, ezért az ott kiírt RPO = 0 éles helyzetben nem garantált. A próba kimenetei: `evidence/flow3-restore-disaster.txt` (helyi, RTO 11 mp) és `evidence/ci/e2e/restore-disaster.txt` (CI, RTO 8 mp); mindkettő kis adatmennyiségen készült (helyi: 9 célpont és 3984 ellenőrzés; CI: 1 célpont és 1 ellenőrzés).

## Nem lefedett

A Kubernetes környezetek adatbázisáról nincs automatikus mentés.