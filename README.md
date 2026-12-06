# Felhő és devops alapok kötelező program

# Watchdog – URL-figyelő szolgáltatás

A Watchdog egy kis léptékű, önállóan fejleszthető és üzemeltethető URL-monitorozó rendszer. A megadott HTTP/HTTPS célpontokat időközönként ellenőrzi, az eredményeket PostgreSQL-ben tárolja, és állapotváltozáskor opcionális webhook-értesítést küld.

## Architektúra röviden

- **FastAPI API:** célpontok felvétele és ellenőrzési eredmények lekérdezése; health/readiness és Prometheus metrikák.
- **Worker:** esedékes ellenőrzések ütemezése, URL-ek lekérése és eredmények rögzítése.
- **PostgreSQL:** tartós tároló a célpontoknak és ellenőrzéseknek.
- **Redis:** feldolgozási sor az ellenőrzésekhez.
- **Webhook:** opcionális jelzés `up`/`down` állapotváltáskor.

A részletes adatfolyamot, adatmodellt, hibamódokat, méretezési becsléseket és biztonsági határokat a [`docs/architecture.md`](docs/architecture.md) írja le. A technológiai döntések az [`docs/adr/`](docs/adr/) könyvtárban találhatók.

## Követelmények

- Docker és Docker Compose plugin
- Git (a forráskód kezeléséhez)

## Helyi indítás Linuxon

A repository gyökérkönyvtárában:

```bash
make up
```

A parancs az `.env.example` alapján létrehozza az `.env` fájlt (ha még nincs), majd felépíti és elindítja a Compose szolgáltatásokat.

Állapotellenőrzés:

```bash
make ps
make smoke
```

Az API alapértelmezett címe: `http://localhost:8000`.

- Liveness: `GET /healthz`
- Readiness: `GET /readyz`
- Prometheus metrikák: `GET /metrics`

Leállítás:

```bash
make down
```

> **Figyelem:** `make clean-data` a Compose adatvolume-ot is törli. PostgreSQL-ben tárolt adatokat megőrizni szeretnél, ezt ne futtasd.

## Tesztelés

```bash
make test
make lint
```

A teszteléshez szükséges környezet és a konfiguráció a projekt fájljaiban található. A parancsok kimenetét és a tényleges sikerességet futtatás után ellenőrizd.

## API használat – példa

Célpont felvétele (a `interval_s` másodpercben értendő):

```bash
curl -sS -X POST http://localhost:8000/targets \
  -H 'Content-Type: application/json' \
  -d '{"url":"https://example.com","interval_s":60}'
```

Az ellenőrzések lekérése a válaszban kapott target ID alapján:

```bash
curl -sS http://localhost:8000/targets/<TARGET_ID>/checks
```

A pontos API-sémát az API implementációja és tesztjei határozzák meg.

## Dokumentáció

- [Architektúra](docs/architecture.md)
- [Helyreállítási runbook](docs/runbook-recovery.md)
- [Biztonsági megfontolások](docs/security.md)
- [SLI/SLO és metrikák](docs/slo.md)
- [Architecture Decision Records (ADR)](docs/adr/)