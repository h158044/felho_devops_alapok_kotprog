# Felhasználói folyamatok

Három folyamat, köztük két hiba- és helyreállítási útvonal. Mindegyiknél szerepel, mi az automatikus ellenőrzés és hol van a futási bizonyíték (lásd [`evidence/README.md`](../evidence/README.md)).

| # | Folyamat | Típus | Automatikus ellenőrzés |
|---|---|---|---|
| 1 | Célpont felvétele és ellenőrzés eredményének lekérése | fő út (+ érvénytelen bemenet) | `scripts/smoke.sh`, `test_e2e.py::test_end_to_end_and_idempotency` |
| 2 | Állapotváltás és webhook-értesítés | hibaút és felépülés | `test_e2e.py::test_notify_only_on_transition`, `scripts/demo-webhook.sh` |
| 3 | Adatvesztés és helyreállítás mentésből | katasztrófa-helyreállítás | `scripts/restore-drill.sh` (CI: `restore-drill`, `restore-drill-disaster`) |

---

## 1. Célpont felvétele és az ellenőrzés eredménye

**Cél.** A felhasználó megad egy URL-t, a rendszer időközönként ellenőrzi, az eredmény tartósan tárolódik és lekérdezhető.

**Szereplők.** Felhasználó, API, PostgreSQL, Redis, worker.

**Előfeltétel.** A Compose stack fut (`make up`), az `/readyz` válaszol.

**Fő út.**

1. A felhasználó elküldi a `POST /targets` kérést (`url`, `interval_s`, 10–86 400 s).
2. Az API validál: csak nyilvános `http(s)` cím fogadható el (ADR 0006: belső nevek, privát, loopback, link-local és metadata-címek tiltva).
3. Az API elmenti a célpontot a PostgreSQL `targets` táblájába (`status = unknown`, `next_check_at` = most), és `201`-gyel visszaadja az azonosítót.
4. A worker ütemező ciklusa kiválasztja az esedékes célpontokat (`FOR UPDATE SKIP LOCKED`), a feladatot a Redis `checks` sorába teszi, és előrébb viszi a `next_check_at` értéket.
5. A worker kiveszi a feladatot, lekéri az URL-t (5 s időkorlát, átirányítás nélkül, a feloldott címek ellenőrzésével).
6. Az eredmény a `checks` táblába kerül (`ok`, `status_code`, `latency_ms`). A `(target_id, scheduled_for)` egyedi kulcs miatt ugyanaz a feladat kétszer nem hoz létre duplikált sort. (A duplikált üzenet feldolgozása ettől még lefut, lásd ADR 0005.)
7. A felhasználó a `GET /targets/{id}/checks` hívással lekérdezi az utolsó 50 ellenőrzést.

**Hibaág: érvénytelen bemenet.** Hibás URL, `interval_s` a tartományon kívül, `localhost` vagy `169.254.169.254` esetén az API `422`-t ad, és semmi nem kerül az adatbázisba. A smoke teszt ezt négy esettel ellenőrzi.

**Várt eredmény.** A célpont újraindítás után is megvan (tartós tárolás), az ellenőrzések rendszeresen érkeznek.

**Bizonyíték.** `evidence/01-api-functional-test.txt` (422 és 201), `01-local-system-start.txt`, `01-background-worker.txt`, `01-persistent-storage.txt`, `01-persistence-after-restart.txt`, `01-idempotency-test.txt`; a CI-ben futott füstpróba: `evidence/ci/e2e/smoke.txt`.

---

## 2. Állapotváltás és webhook-értesítés (hiba és felépülés)

**Cél.** Ha egy célpont elérhetetlenné válik, majd helyreáll, a rendszer pontosan egyszer értesít állapotváltásonként.

**Szereplők.** Worker, PostgreSQL, webhook-fogadó (`webhook-sink`, a Compose `demo` profilja).

**Előfeltétel.** `.env`: `WEBHOOK_URL=http://webhook-sink:9000/`, indítás `docker compose --profile demo up -d`. Üres `WEBHOOK_URL` esetén az értesítés ki van kapcsolva.

**Fő út.**

1. A felhasználó felvesz egy célpontot, amely nem érhető el (nem feloldható név).
2. A worker ellenőrzése sikertelen: `ok = false`, `status_code = null`, a célpont állapota `unknown` → `down`.
3. Az állapotváltás miatt a worker `POST`-ot küld a webhookra: `{"url": "...", "status": "down"}`.
4. A következő ellenőrzések is `down`-t adnak, de értesítés **nem** megy ki (csak a váltás értesít).
5. A célpont helyreáll. A következő sikeres ellenőrzés `down` → `up` váltást okoz, és kimegy a `{"url": "...", "status": "up"}` értesítés.

A szabály a kódban: `should_notify(prev, new)` igaz `* → down` (ha előtte nem `down` volt) és `down → up` esetén. Az `unknown → up` váltás nem értesít.

**Hibaág: a webhook nem érhető el.** A `notify` 5 s után feladja, a naplóba `webhook failed` kerül. Az ellenőrzés eredménye és az állapot ettől még elmentődik, az értesítés viszont **nem próbálkozik újra**. Ez ismert korlát, tudatos egyszerűsítés.

**Kipróbálás.**

```bash
make up
# .env: WEBHOOK_URL=http://webhook-sink:9000/
make demo-webhook          # = sh scripts/demo-webhook.sh
mkdir -p evidence && sh scripts/demo-webhook.sh 2>&1 | tee evidence/flow2-webhook-demo.txt
```

A script a helyreállást úgy szimulálja, hogy az adatbázisban a célpont URL-jét egy elérhető címre írja át, mert az API-nak nincs módosító végpontja.

**Automatikus ellenőrzés.** `test_notify_only_on_transition`: `down` → (második `down`, nincs értesítés) → `up`, a hívások listája `["down", "up"]`.

**Bizonyíték.** `evidence/01-webhook-integration-test.txt`; a futtatás után `evidence/flow2-webhook-demo.txt`.

---

## 3. Adatvesztés és helyreállítás mentésből

**Cél.** Az adatbázis tartalmának elvesztése után a rendszer a mentésből visszaállítható, és működik.

**Szereplők.** Üzemeltető, PostgreSQL, `scripts/backup.sh`, `scripts/restore-drill.sh`, API, worker.

**Előfeltétel.** A stack fut, van benne adat (legalább egy célpont és néhány ellenőrzés; a `make smoke` ezt létrehozza).

**Fő út (katasztrófa-próba).**

1. Az API és a worker leáll, hogy a mentés alatt ne legyen írás.
2. A script rögzíti a sorszámokat (`targets`, `checks`).
3. Mentés készül: `pg_dump -Fc` a `backups/` mappába (nincs verziókövetve).
4. **Incidens:** a `public` séma törlése. A táblák és az adatok elvesznek.
5. Visszaállítás: `pg_restore` a mentésből.
6. A script összeveti a sorszámokat az incidens előttiekkel. Eltérés esetén `FAIL`.
7. API és worker újraindul, majd lefut a `smoke.sh` (teljes út: API → Postgres → Redis → worker → Postgres → API).
8. A script kiírja a mért RTO-t (incidenstől a sikeres füstpróbáig). Az RPO 0, mert a mentés közvetlenül az incidens előtt készült.

**Hibaágak.**

| Hiba | A rendszer viselkedése |
|---|---|
| a mentés üres | `backup.sh` `FAIL`-lel leáll, a fájlt törli |
| a visszaállított sorszám eltér | `restore-drill.sh` `FAIL`, a rendszer nem indul újra "sikeresként" |
| a füstpróba elbukik | `FAIL`, a runbook szerint vizsgálandó (`docker compose logs`) |
| nincs `CONFIRM=yes` | a romboló mód nem fut le |

**Kipróbálás.**

```bash
make restore-drill                 # nem romboló: visszaállítás külön adatbázisba, sorszámok összevetése
mkdir -p evidence
CONFIRM=yes sh scripts/restore-drill.sh disaster 2>&1 | tee evidence/flow3-restore-disaster.txt
```

A `make restore-drill-disaster` ugyanezt futtatja, de a kimenet mentéséhez a fenti `tee`-s forma kell.

**Automatikus ellenőrzés.** A CI `e2e` jobja mindkét módot lefuttatja, a kimenet a `e2e-evidence` artifactban van. A teljes eljárás a [runbookban](runbook-recovery.md#adatvesztés-vagy-sérült-adatbázis) található.

**Bizonyíték.** `evidence/flow3-restore-disaster.txt` (helyi futás, RTO 11 mp) és a CI-ben futott `evidence/ci/e2e/restore-disaster.txt` (RTO 8 mp), mindkettőben az RTO/RPO sor. Mindkét futás kis adatmennyiségen készült (helyi: 9 célpont és 3984 ellenőrzés; CI: 1 célpont és 1 ellenőrzés), ezért az RTO nem terhelt rendszerre vonatkozik.

**Kapcsolódó helyreállítás: hibás verzió visszavonása (Kubernetes).** Ha nem az adat, hanem egy új verzió a hiba, a Git-commit visszavonása (`git revert`) a megoldás, az Argo CD visszaállítja az előző image-et. Bizonyíték: [`evidence/gitops-07-rollback.txt`](../evidence/gitops-07-rollback.txt).