# Watchdog – URL-figyelő szolgáltatás

[![CI](https://github.com/h158044/felho_devops_alapok_kotprog/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/h158044/felho_devops_alapok_kotprog/actions/workflows/ci.yml)

Felhő és DevOps alapok kötelező program. A Watchdog egy egy fő által fejleszthető és üzemeltethető URL-monitorozó rendszer: a megadott HTTP/HTTPS célpontokat időközönként ellenőrzi, az eredményeket PostgreSQL-ben tárolja, és állapotváltáskor (le, majd helyreáll) opcionális webhook-értesítést küld.

A repository a teljes életciklust lefedi: helyi környezet, tesztek és CI, biztonsági vizsgálat és SBOM, Helm alapú telepítés három környezetbe, GitOps (Argo CD), megfigyelhetőség SLO-kkal, mentés és helyreállítási próba.

## Tartalom

- [Architektúra röviden](#architektúra-röviden)
- [Követelmények](#követelmények)
- [Gyorsindítás (Docker Compose)](#gyorsindítás-docker-compose)
- [API](#api)
- [Felhasználói folyamatok](#felhasználói-folyamatok)
- [Megfigyelhetőség és SLO](#megfigyelhetőség-és-slo)
- [Tesztelés és CI](#tesztelés-és-ci)
- [Biztonság, artifactok, SBOM](#biztonság-artifactok-sbom)
- [Mentés és helyreállítás](#mentés-és-helyreállítás)
- [Kubernetes és GitOps](#kubernetes-és-gitops)
- [Make célok](#make-célok)
- [Hibaelhárítás](#hibaelhárítás)
- [Bizonyítékok](#bizonyítékok)
- [Dokumentáció](#dokumentáció)
- [AI-használat](#ai-használat)
- [Ismert korlátok](#ismert-korlátok)

## Architektúra röviden

```mermaid
flowchart LR
    U[Felhasználó] -->|POST /targets| API[FastAPI API]
    API --> PG[(PostgreSQL)]
    W[Worker ütemező] -->|esedékes célpontok| PG
    W -->|feladat| R[(Redis sor)]
    R --> W2[Worker feldolgozó]
    W2 -->|HTTP lekérés| T[Célpont URL]
    W2 -->|eredmény| PG
    W2 -.->|állapotváltás| WH[Webhook]
    U -->|GET /targets/id/checks| API
    P[Prometheus] -->|scrape| API
    P -->|scrape| W
    G[Grafana] --> P
```

- **FastAPI API:** célpontok felvétele és eredmények lekérdezése; health, readiness, Prometheus metrikák.
- **Worker:** esedékes ellenőrzések ütemezése, URL-ek lekérése, eredmények rögzítése, értesítés.
- **PostgreSQL:** tartós tároló (`targets`, `checks`); a séma Alembic migrációval jön létre.
- **Redis:** feldolgozási sor; az adatírás idempotens (egyedi kulcs: `target_id`, `scheduled_for`; a duplikált üzenet nem hoz létre második sort, de feldolgozása lefut, lásd ADR 0005).
- **Webhook:** opcionális jelzés `up`/`down` állapotváltáskor.

A részletes adatfolyamot, adatmodellt, hibamódokat, méretezési becsléseket és biztonsági határokat a [`docs/architecture.md`](docs/architecture.md) írja le, a döntések indoklása az [`docs/adr/`](docs/adr/) mappában van.

## Követelmények

| Mire | Mi kell |
|---|---|
| Helyi futtatás | Docker, Docker Compose plugin, Git, `make`, `curl` |
| Tesztek és lint helyben | Python 3.12 (a tesztek Docker-konténereket indítanak, ezért Docker is kell) |
| Kubernetes bemutató | `kind`, `kubectl`, `openssl` |
| Riasztási szabályok tesztje | Docker (a `promtool` konténerben fut) |

## Gyorsindítás (Docker Compose)

```bash
git clone https://github.com/h158044/felho_devops_alapok_kotprog.git
cd felho_devops_alapok_kotprog
make up        # .env létrehozása a mintából, build, indítás
make smoke     # végigpróbálja a teljes utat
```

A `make up` az `.env.example`-ből létrehozza az `.env` fájlt (ha még nincs). A mintában csak helyi demóértékek vannak, valódi titkot ide ne írj; az `.env` nincs verziókövetve.

Az API: `http://localhost:8000`. Leállítás: `make down`.

> **Figyelem:** a `make clean-data` a Compose adatvolume-ot is törli, vagyis a PostgreSQL-ben tárolt adatok elvesznek.

## API

| Végpont | Leírás |
|---|---|
| `POST /targets` | Célpont felvétele: `{"url": "https://example.com", "interval_s": 60}`. `interval_s`: 10–86 400 s (alapérték 30). `201` + `{"id", "url"}`; érvénytelen bemenetre `422` |
| `GET /targets/{id}/checks` | Az utolsó 50 ellenőrzés (`ok`, `status_code`, `latency_ms`, `at`); ismeretlen azonosítóra `404` |
| `GET /healthz` | Liveness |
| `GET /readyz` | Readiness (adatbázis-elérés) |
| `GET /metrics/` | Prometheus metrikák |

Csak nyilvános `http(s)` cím fogadható el: a belső nevek, privát, loopback, link-local és metadata-címek tiltottak (SSRF-védelem, [ADR 0006](docs/adr/0006-bemenetvalidacio-ssrf.md)).

```bash
curl -sS -X POST http://localhost:8000/targets \
  -H 'Content-Type: application/json' \
  -d '{"url":"https://example.com","interval_s":60}'

curl -sS http://localhost:8000/targets/<TARGET_ID>/checks
```

A worker metrikái a `:9100/metrics` végponton érhetők el.

## Felhasználói folyamatok

A [`docs/user-flows.md`](docs/user-flows.md) három folyamatot ír le, köztük két hiba- és helyreállítási útvonalat:

| # | Folyamat | Kipróbálás |
|---|---|---|
| 1 | Célpont felvétele és az ellenőrzés eredménye | `make up && make smoke` |
| 2 | Állapotváltás és webhook-értesítés (le, majd helyreáll) | `make demo-webhook` |
| 3 | Adatvesztés és helyreállítás mentésből (mentés, katasztrófa, restore, smoke) | `make restore-drill`, `CONFIRM=yes sh scripts/restore-drill.sh disaster` |

**Webhook-demó.** Az `.env`-ben `WEBHOOK_URL=http://webhook-sink:9000/` legyen (üresen az értesítés ki van kapcsolva), majd `make demo-webhook`. A script elindítja a `webhook-sink` demó-fogadót (Compose `demo` profil), felvesz egy nem elérhető célpontot, megvárja a `down` értesítést, majd a helyreállást az URL adatbázisbeli átírásával szimulálja, és megvárja az `up` értesítést. Kimenet mentése:

```bash
sh scripts/demo-webhook.sh 2>&1 | tee evidence/flow2-webhook-demo.txt
```

**Katasztrófa-próba.** Az API és a worker leáll, mentés készül, a séma törlődik, a visszaállítás után a script összeveti a sorszámokat, újraindítja a szolgáltatásokat, lefuttatja a füstpróbát és kiírja a mért RTO-t:

```bash
CONFIRM=yes sh scripts/restore-drill.sh disaster 2>&1 | tee evidence/flow3-restore-disaster.txt
```

## Megfigyelhetőség és SLO

```bash
make up-obs      # a stack + Prometheus és Grafana
make obs-check   # riasztási szabályok ellenőrzése és tesztje (promtool)
```

- Prometheus: <http://localhost:9090> (szabályok: `observability/rules.yml`, tesztek: `observability/tests/rules_test.yml`)
- Grafana: <http://localhost:3000>, felhasználó `admin`, jelszó a `GRAFANA_ADMIN_PASSWORD` értéke az `.env`-ből (alapérték: `admin-dev-only`). A dashboard (`observability/grafana/dashboards/watchdog.json`) automatikusan betöltődik.
- Naplók: strukturált (JSON), kérés-azonosítóval (`docker compose logs api worker`).

| SLI | SLO |
|---|---|
| API sikeresség (nem 5xx válaszok aránya) | 99,5% |
| API késleltetés (p95) | 500 ms alatt |
| Frissesség (nincs késő ellenőrzés) | 99% |

Hét riasztás fedi az API és a worker kiesését, a hibakeret gyors és lassú égését, a késleltetést, a késő ellenőrzéseket és a sor torlódását. A definíciókat, az indoklást, a runbook-hivatkozásokat és az ismert korlátokat a [`docs/slo.md`](docs/slo.md) tartalmazza. Alertmanager és külső értesítés nincs; a riasztások a Prometheus felületén látszanak.

## Tesztelés és CI

```bash
python3 -m venv .venv && . .venv/bin/activate
pip install -r requirements-dev.txt
make test    # pytest, 70%-os lefedettségi küszöb
make lint    # ruff, ruff format --check, mypy
make check-repo   # repository-higiénia (hivatkozások, kötelező fájlok, nincs titok, nincs :latest)
```

A tesztek valódi PostgreSQL-lel és Redisszel futnak (helyben testcontainers, CI-ben service container). A CI-futás (2026-12-12, `evidence/ci/test-results/junit.xml`) 52 tesztesetet futtatott hiba nélkül, a soralapú lefedettség 88,1% (a küszöb 70%); a nyers jelentés az `evidence/ci/test-results/` mappában van, a futások listája az `evidence/ci-runs.txt` fájlban. Lefedett: API-validáció, SSRF-szabályok, az ellenőrzés (`probe`), az idempotens feldolgozás, a kettős sorba tétel tiltása és az értesítés csak állapotváltáskor.

A GitHub Actions munkafolyamatok (`.github/workflows/`):

| Workflow | Mikor | Mit csinál |
|---|---|---|
| `ci.yml` | minden push és pull request | lint, mypy, tesztek lefedettséggel (JUnit és coverage artifact); gitleaks a teljes historyn; Trivy fájlrendszer-vizsgálat; `check-repo`; Helm lint és kubeconform három környezetre; `promtool` szabályteszt; Compose e2e: `make up-obs`, füstpróba, mentés-visszaállítás és katasztrófa-próba, Prometheus-pillanatkép (`e2e-evidence` artifact) |
| `release.yml` | `v*` tag push | először a teljes `ci.yml` lefut a tag commitján (hiba esetén a kiadás nem indul tovább), utána image build és push GHCR-be, Trivy-jelentés, CycloneDX SBOM (artifact), biztonsági kapu (javítható CRITICAL esetén leáll), a dev és staging image tag átírása a gitben |
| `promote-prod.yml` | kézi indítás | a prod tag átírása külön ágon és pull request a `main` felé |

## Biztonság, artifactok, SBOM

- **Titkok:** a repóban nincs titok; az `.env` kizárt, az `.env.example` csak helyi demóértéket tartalmaz. Gitleaks fut a CI-ben a teljes historyn; a helyi futás eredménye (36 commit, nincs találat) az `evidence/gitleaks.txt` fájlban van. Kubernetesben a jelszót a `scripts/k8s-up.sh` futásidőben generálja, és Secretként él a klaszterben (nem kerül a gitbe). A webhook URL jelenleg a Helm értékfájlból (`webhookUrl`) kerül a podokba, nem Secretből: a demóban üres, érzékeny (tokent tartalmazó) URL-hez Secretre kellene cserélni (`docs/security.md`). A jelszórotálás leírt, de nincs kipróbálva.
- **Artifactok:** az image `ghcr.io/<felhasználó>/watchdog:<verzió>`, a verzió a git tagből jön; nincs `latest` címke.
- **Vizsgálat:** Trivy a fájlrendszerre (CI, HIGH és CRITICAL esetén bukik) és az image-re (release: HIGH és CRITICAL jelentés, de a kapu csak javítható CRITICAL esetén áll le); a SBOM CycloneDX formátumú, release artifactként letölthető. A `0.1.7` image jelentése és SBOM-ja a repóban is megvan (`evidence/trivy-0.1.7.txt`: 9 javítható HIGH, 0 CRITICAL, mind az alap operációs rendszer csomagjaiban; `evidence/sbom-0.1.7.cdx.json`: 122 komponens). Az eredmény értelmezését és az elfogadott kockázatot a `docs/security.md` írja le.
- **Konténer-keményítés:** nem root felhasználó, `readOnlyRootFilesystem`, `capabilities: drop ALL`, `seccomp: RuntimeDefault`, verziócímkével rögzített base image (digest nélkül, lásd [`docs/security.md`](docs/security.md)).
- **Bemenetvalidáció:** SSRF-védelem az API-ban és a workerben.

Részletek, rotálás és elfogadott kockázatok: [`docs/security.md`](docs/security.md).

## Mentés és helyreállítás

```bash
make backup           # pg_dump a backups/ mappába (nincs verziókövetve)
make restore-drill    # nem romboló: visszaállítás külön adatbázisba, sorszámok összevetése
CONFIRM=yes sh scripts/restore-drill.sh disaster   # romboló: séma törlése, visszaállítás, füstpróba, mért RTO
```

A teljes eljárás (kiesések, visszaállítás kézzel, verzió visszavonása) a [`docs/runbook-recovery.md`](docs/runbook-recovery.md) fájlban van. A mentés kézi és helyi; a Kubernetes környezetek adatbázisáról nincs automatikus mentés.

## Kubernetes és GitOps

A kívánt állapot a gitben van: Helm chart (`deploy/chart/`), környezetenkénti értékek (`deploy/chart/ci-values/{dev,staging,prod}.yaml`) és Argo CD Application objektumok (`deploy/argocd/`).

| Környezet | Namespace | Replikák (api / worker) | Szinkron |
|---|---|---|---|
| dev | `watchdog-dev` | 1 / 1 | automatikus (`prune`, `selfHeal`) |
| staging | `watchdog-staging` | 2 / 1 | automatikus |
| prod | `watchdog-prod` | 3 / 2 (PodDisruptionBudget) | kézi |

```bash
make k8s-up      # kind klaszter, Argo CD, Secretek, Application objektumok
make k8s-down    # klaszter törlése
```

**Kiadás:** `git tag v0.1.8 && git push origin v0.1.8` elindítja a Release workflow-t; sikeres vizsgálat után a bot átírja a dev és staging tagjét, az Argo CD szinkronizál. **Prod:** Actions → *Promote to prod* → tag megadása → a megnyíló PR mergelése → kézi Sync az Argo CD-ben. **Visszavonás:** `git revert <a verziót emelő commit>` és push; az adatbázissémát ez nem állítja vissza.

Szükséges GitHub beállítások, hibaelhárítás és a kipróbálások eredménye (drift-javítás, rollback): [`docs/gitops.md`](docs/gitops.md).

## Make célok

| Parancs | Mit csinál |
|---|---|
| `make up` / `make down` | Compose stack indítása / leállítása |
| `make up-obs` | stack + Prometheus + Grafana |
| `make ps`, `make logs` | állapot, naplók |
| `make smoke` | füstpróba a futó rendszeren |
| `make demo-webhook` | webhook-folyamat bemutatása |
| `make test`, `make lint` | tesztek, statikus ellenőrzés |
| `make check-repo` | repository-ellenőrzés |
| `make obs-check` | Prometheus-szabályok és tesztjeik |
| `make backup` | adatbázis-mentés |
| `make restore-drill`, `make restore-drill-disaster` | helyreállítási próba (nem romboló / romboló) |
| `make build` | az API image helyi buildje |
| `make k8s-up`, `make k8s-down` | kind klaszter létrehozása / törlése |
| `make clean-data` | leállítás és az adatvolume törlése |

## Hibaelhárítás

| Tünet | Ok és megoldás |
|---|---|
| `required variable GRAFANA_ADMIN_PASSWORD is missing a value` | régi `.env` vagy régi compose fájl; vedd fel a változót az `.env`-be (`GRAFANA_ADMIN_PASSWORD=admin-dev-only`) |
| Két változó egy sorba került az `.env`-ben (pl. `WEBHOOK_URL=…GRAFANA_ADMIN_PASSWORD=…`) | hiányzó sortörés; külön sorba kell írni őket |
| `cp: warning: behavior of -n is non-portable` | ártalmatlan figyelmeztetés |
| `Found orphan containers` | ártalmatlan, az `up-obs` konténerei maradtak meg; `--remove-orphans` eltünteti |
| `make: No rule to make target …` | régi Makefile; frissítsd a repót |
| `make test` hibázik | Docker fusson, a virtuális környezetben legyen telepítve a `requirements-dev.txt` |
| Az API nem lesz kész | `make ps`, `docker compose logs migrate api` |

További hibák kezelése: [`docs/runbook-recovery.md`](docs/runbook-recovery.md) és a [`docs/gitops.md`](docs/gitops.md) hibaelhárítási táblázata.

## Bizonyítékok

Az [`evidence/`](evidence/README.md) mappa a futási kimeneteket tartalmazza, fájlonként a folyamatokhoz és a követelményekhez rendelve: helyi indítás és működés, idempotencia, tartós tárolás, webhook, katasztrófa-helyreállítás, GitOps (Argo CD, rollback, drift). A CI futási eredményei is a repóban vannak: a futások listája (`ci-runs.txt`), az e2e-kimenetek és a tesztjelentések (`ci/`), a biztonsági vizsgálatok (`trivy-0.1.7.txt`, `sbom-0.1.7.cdx.json`, `gitleaks.txt`). A CI ezeket artifactként (`e2e-evidence`, `test-results`, `security-<verzió>`) is menti, de az artifactok idővel lejárnak.

## Dokumentáció

- [Architektúra](docs/architecture.md)
- [Felhasználói folyamatok](docs/user-flows.md)
- [Architecture Decision Records (ADR)](docs/adr/)
- [GitOps folyamat](docs/gitops.md)
- [SLI/SLO és metrikák](docs/slo.md)
- [Helyreállítási runbook](docs/runbook-recovery.md)
- [Biztonsági megfontolások](docs/security.md)
- [Bizonyítékok](evidence/README.md)
- [AI-használat szakmai dokumentációja](REPORT.md)

## AI-használat

Az AI-asszisztens használatát, az elfogadott és javított javaslatokat, valamint az ellenőrzés módszereit a [`REPORT.md`](REPORT.md) dokumentálja.

## Ismert korlátok

- A prod szinkron kézi lépés; a prod PR-hoz nincs kötelező reviewer, és a `main` branch protection a repóból nem igazolható (GitHub-beállítás).
- Az image-kapu csak CRITICAL-ra áll le; a base image javítható HIGH találatai elfogadott kockázatok (`docs/security.md`). A base image és az Actions nincs digestre rögzítve.
- A Prometheus és a Grafana csak a Compose stackben fut, a Kubernetes környezetekben nincs.
- A webhook-értesítés egyszeri, hiba esetén nincs újrapróbálás.
- A duplikált üzenet nem hoz létre második `checks` sort (egyedi kulcs), de a feldolgozása lefut: a `rowcount == 0` védelem nem működik (`-1` az érték), ezért egy felesleges lekérés és többszörösen számolt `checks_total` lehetséges (ADR 0005).
- A Redis nem tartós, és a Kubernetes környezetek Postgres-ének nincs automatikus mentése.
- DNS-rebinding kockázat a névfeloldás és a kapcsolódás között; a teljes védelemhez egress-szűrés kellene.
- A mentés kézi és helyi.
- A webhook URL Helm-értékből jön, nem Secretből; a Secret-alapú kezelés nincs megvalósítva. A jelszórotálás és a Secret-csere leírt, de nincs kipróbálva.
- A `v0.1.7` Release futás (1 p 14 mp) rövidebb, mint egy teljes CI-futás (kb. 1 p 50 mp), ezért az feltehetően még a `ci.yml` meghívása (`needs: ci`) előtti workflow-változattal készült. A kiadási kapu futási bizonyítéka új tag (pl. `v0.1.8`) kiadásával készíthető.
- A mért SLO-értékek (`docs/slo.md`) generált forgalom nélkül készültek, ezért inkább a mérés működését, mint a terhelhetőséget igazolják.
- Az adatbázis-migrációk visszafelé kompatibilitását csak egyetlen (kezdeti) migráció fedi; séma-módosító kiadás visszavonása nincs kipróbálva (`docs/gitops.md`).