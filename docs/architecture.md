# Architektúra

A Watchdog egy URL-figyelő: a felhasználó megad egy webcímet és egy ellenőrzési gyakoriságot, a rendszer
időközönként lekéri a címet, eltárolja az eredményt, és állapotváltozáskor (le- vagy visszaállás) opcionálisan
webhookon értesít. Egy ember által fejleszthető és üzemeltethető méretre készült.

## Az adat útja

```mermaid
flowchart LR
  U[Felhasználó] -->|POST /targets| API
  API -->|target sor| PG[(PostgreSQL)]
  W[Worker] -->|esedékes targetek, SKIP LOCKED| PG
  W -->|LPUSH| R[(Redis sor)]
  R -->|BRPOP| W
  W -->|HTTP GET, 5 s timeout| T[Célpont URL]
  W -->|check sor, ON CONFLICT DO NOTHING| PG
  W -->|csak állapotváltozáskor| N[Webhook]
  U -->|GET /targets/id/checks| API
  API --> PG
  API -. /metrics .-> P[Prometheus]
  W -. /metrics :9100 .-> P
```

1. A felhasználó `POST /targets`-szel felvesz egy URL-t. Az API validálja (séma, `interval_s` 10–86 400 s, nem belső cím),
   és a `targets` táblába írja. A `next_check_at` alapértéke az aktuális idő.
2. A worker ciklusa lekérdezi az esedékes targeteket (`next_check_at <= now()`), mindegyikhez egy üzenetet tesz a Redis
   `checks` listájára, majd előrelépteti a `next_check_at` értéket `interval_s`-sel.
3. Ugyanaz a worker a sorból kivesz egy üzenetet, lekéri a célpontot, és a `checks` táblába írja az eredményt
   (`ok`, `status_code`, `latency_ms`).
4. Ha a target állapota megváltozott (`up`↔`down`), és be van állítva `WEBHOOK_URL`, értesítést küld.
5. A felhasználó a `GET /targets/{id}/checks` végponton olvassa vissza az utolsó 50 ellenőrzést.

## Komponensek és felelősségek

| Komponens | Feladat | Miért kell |
|---|---|---|
| API (FastAPI) | célpontok felvétele, eredmények kiolvasása, `/healthz`, `/readyz`, `/metrics` | a felhasználó egyetlen belépési pontja |
| Worker | ütemezés, URL-lekérés, eredmény írása, értesítés | az ellenőrzés lassú és hibázhat, ezért kérésen kívül fut |
| PostgreSQL | célpontok és ellenőrzések tartós tárolása | az eredmény nem veszhet el újraindításkor; az egyedi kulcs adja az idempotenciát |
| Redis | esedékes ellenőrzések sora | szétválasztja az ütemezést és a végrehajtást, és párhuzamos workereket enged |
| Webhook (külső) | értesítés állapotváltozáskor | opcionális integráció |

Az API és a worker egy Python-csomagból és egyetlen image-ből épül (ADR 0001), csak az indítási parancsuk különbözik.

## Adatmodell

- `targets(id, url, interval_s, status, next_check_at)`: `status` értéke `unknown`, `up` vagy `down`.
- `checks(id, target_id → targets.id, scheduled_for, ok, status_code, latency_ms)` és
  `UNIQUE(target_id, scheduled_for)`.

A `scheduled_for` az ütemezett időpont, nem a lekérés tényleges ideje. Ugyanaz az ütemezett üzenet kétszer feldolgozva
sem hoz létre második sort (ADR 0005).

Az értesítési szabály (`logic.should_notify`): `down` állapotba lépéskor és `down`-ból `up`-ba visszatéréskor küld;
ismételt `down` vagy `up` eredménynél nem. Az `unknown → up` nem értesít.

## Hibamódok

| Mi esik ki | Mi történik | Helyreállás |
|---|---|---|
| Redis | a worker `backend error, retry in Ns` naplóz, exponenciális backoffal (1→30 s) újrapróbál; a `LPUSH` hibája miatt a tranzakció visszagörgetődik, így az esedékes target `next_check_at` értéke nem lép előre, a kiesés alatt viszont nem fut ellenőrzés; a sorban már lévő üzenetek a nem tartós Redisben elveszhetnek | a Redis visszatérése után a worker újra beütemezi az esedékes targeteket; a késést az `overdue_targets` mutató és a freshness SLI mutatja |
| PostgreSQL | az API `/readyz` hibát ad; a worker ugyanúgy retry-backoffra áll | a kapcsolat visszatérésekor magától folytatódik; adatvesztésnél restore (docs/runbook-recovery.md) |
| Célpont nem érhető el | `ok=false`, `status_code=null`, a target `down` lesz | automatikus, a következő sikeres ellenőrzés `up`-ra állítja |
| Webhook nem érhető el | a hiba naplózódik (`webhook failed`), az ellenőrzés nem vész el és nem áll le | az értesítés elmarad, újraküldés nincs (tudatos egyszerűsítés) |
| Worker összeomlik üzenet közben | az üzenet elveszhet; ha a sorba írás után történik, duplikátum lehet | a `UNIQUE` kulcs miatt a duplikátum ártalmatlan |
| Worker SIGTERM | az aktuális feladat után leáll | a Kubernetes `terminationGracePeriodSeconds` ad rá időt |

A kézbesítés *legalább egyszeri* (at-least-once). Az adatbázisban a hatás egyszeri: a `UNIQUE` kulcs és az `ON CONFLICT DO NOTHING` miatt egy üzenetből legfeljebb egy `checks` sor lesz. A duplikált üzenet feldolgozása viszont nem áll meg a beszúrás után (a `rowcount == 0` feltétel nem működik, lásd ADR 0005), ezért egy felesleges lekérést és egy többszörösen számolt `checks_total` értéket okozhat.

## Méretezés és korlátok

A worker egy szálon, sorban dolgoz. Egy ellenőrzés legfeljebb 5 másodpercig tart (timeout). Ha egy lekérés átlagosan
*L* másodperc, egy worker kb. 1/*L* ellenőrzést végez másodpercenként. Ebből számolt (nem mért) becslés:

| Átlagos lekérés | Egy worker kapacitása | Kiszolgálható target 30 s-es intervallummal |
|---|---|---|
| 200 ms | ~5 ellenőrzés/s | ~150 |
| 1 s | ~1 ellenőrzés/s | ~30 |
| 5 s (timeout, leállt célpont) | ~0,2 ellenőrzés/s | ~6 |

Ez egy személyes vagy kis csapatos monitor léptéke (tíz–száz URL). Ennél több célpontra a worker replikák száma
növelhető: az esedékes sorok kiválasztása `FOR UPDATE SKIP LOCKED`, így két worker nem ütemezi ugyanazt a targetet,
és az idempotens írás miatt a párhuzamosság biztonságos. A Redis és a Postgres egy példányban elég; nincs szükség
külső üzenetküldő rendszerre vagy szolgáltatásfelderítésre. A `interval_s` alsó határa (10 s) a worker terhelését védi.

Nem cél: nagy terhelés, többrégiós ellenőrzés, hitelesített célpontok, ütemezett karbantartási ablakok.

## Bemeneti korlátok és biztonsági határ

A worker a felhasználó által megadott címet kérdezi le a szerver oldaláról, ezért tilos a belső hálózat elérése (SSRF):

- csak `http` és `https` séma engedett;
- az API elutasítja az IP-literálokat, ha nem nyilvánosak (loopback, privát, link-local, CGNAT, multicast, felhős
  metadata-cím `169.254.169.254`), a `localhost`-ot, a belső utótagokat (`.local`, `.internal`, `.svc`,
  `.cluster.local`) és az egycímkés neveket (pl. a Compose `db` vagy `redis` szolgáltatás);
- a worker lekérés előtt feloldja a nevet, és ha bármelyik cím nem nyilvános, nem kapcsolódik;
- a worker nem követ átirányítást, mert egy nyilvános cím átirányíthatna belső címre (a 3xx válasz elérhetőnek számít).

Ismert korlát: a feloldás és a tényleges kapcsolódás között a DNS változhat (DNS rebinding). Éles használathoz
kimenő forgalom szűrése (NetworkPolicy, egress proxy) is kellene; ez a labor környezetében nincs meg (docs/security.md).

## Környezetek

Három környezet van a Helm chart értékfájljaival (`deploy/chart/ci-values/`):

| Környezet | API replika | PDB | Cél |
|---|---|---|---|
| dev | 1 | nincs | helyi fejlesztés és kind |
| staging | 2 | nincs | kiadás előtti próba |
| prod | 3 | van | kiadási minta |

A helyi fejlesztés Docker Compose-szal fut (`docker-compose.yml`); a Kubernetes-bemutató kind-on.

## Megfigyelhetőség

Az API (`/metrics/`) és a worker (`:9100/metrics`) Prometheus-metrikát ad, a naplók JSON-ak `request_id`-val.
A `make up-obs` a Compose-stack fölé Prometheust és Grafanát indít (`docker-compose.observability.yml`); a szabályok
(`observability/rules.yml`), a szabálytesztek és a dashboard (`observability/grafana/dashboards/watchdog.json`) a repóban vannak.
Az SLI-k, SLO-k és a riasztások leírása: `docs/slo.md`. A Kubernetes környezetekben Prometheus nincs.

## Döntések

ADR 0001 nyelv és keretrendszer · 0002 PostgreSQL · 0003 Redis-sor · 0004 Helm · 0005 idempotens feldolgozás ·
0006 bemenetvalidáció és SSRF-védelem · 0007 infrastruktúra kódként és titokkezelés.