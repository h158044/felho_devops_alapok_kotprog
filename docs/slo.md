# SLI, SLO és metrikák

Ez a dokumentum rögzíti, mit mérünk, mi számít elfogadhatónak, és mit teszünk, ha nem teljesül.

A számítások helye: `observability/rules.yml`, a tesztjeiké: `observability/tests/rules_test.yml`.

## Indítás

A megfigyelhetőségi környezet indítása:

```bash
make up-obs
```

Prometheus: [http://localhost:9090](http://localhost:9090)

Grafana: [http://localhost:3000](http://localhost:3000)

A szabályok ellenőrzése:

```bash
make obs-check
```

Az SLI-k mérése a futó Prometheus rendszerből:

```bash
sh scripts/measure-slo.sh 30m
```

A mérési eredmények mentése:

```bash
LOAD=0 sh scripts/measure-slo.sh 30m 2>&1 | tee evidence/slo-measurement.txt
```

## Metrikák

| Metrika | Forrás | Jelentés |
|---|---|---|
| `http_requests_total{method,path,status}` | API `/metrics/` | Kérések száma HTTP metódus, útvonal és státuszkód szerint. |
| `http_request_duration_seconds{path}` | API | HTTP kérések válaszideje másodpercben. |
| `checks_total{result}` | Worker `:9100/metrics` | Elvégzett ellenőrzések száma eredmény szerint. |
| `queue_length` | Worker | A Redis sor hossza. |
| `overdue_targets` | Worker | A 2x intervallumnál többet késő célpontok száma. |

## SLI-k és SLO-k

Az értékelési ablak alapértelmezett hossza 7 nap, amely megfelel a helyi Prometheus adatmegőrzési időtartamának.

A tényleges mérés során a `scripts/measure-slo.sh` szkript 30 perces ablakot is támogat.

| SLI | Definíció | SLO | Indoklás |
|---|---|---|---|
| API sikeresség | Nem 5xx válaszok aránya, a `/metrics` útvonal kizárásával. | 99,5% | Egy helyi API-példány működik, a rövid újraindítások elfogadhatók. |
| API késleltetés | HTTP válaszidők 95. percentilise (p95). | 500 ms alatt | Az API adatbázis-műveleteket végez, a lassabb lekérdezések a workerben futnak. |
| Frissesség | Az idő aránya, amikor `overdue_targets == 0`. | 99% | A felhasználói értéket az időben elvégzett ellenőrzések biztosítják. |

### Hibakeret

Az API sikerességi SLO-ja alapján a hibakeret 0,5% hibás kérés.

Ha a hibakeret elfogy, új funkciók fejlesztése helyett megbízhatósági javítások következnek.

## Riasztások

| Riasztás | Feltétel | Teendő (runbook) |
|---|---|---|
| `WatchdogApiDown` | Az API scrape sikertelen 2 percig. | [API nem elérhető](runbook-recovery.md#api-nem-elerheto) |
| `WatchdogWorkerDown` | A worker scrape sikertelen 2 percig. | [Worker nem fut](runbook-recovery.md#worker-nem-fut) |
| `WatchdogApiErrorBudgetFastBurn` | Hibaarány > 7,2% az 5 perces és 1 órás ablakban. | [Magas hibaarány](runbook-recovery.md#api-hibaarany-nagy) |
| `WatchdogApiErrorBudgetSlowBurn` | Hibaarány > 3% a 30 perces és 6 órás ablakban. | [Magas hibaarány](runbook-recovery.md#api-hibaarany-nagy) |
| `WatchdogApiLatencyHigh` | A p95 válaszidő > 500 ms 10 percig. | Naplók és adatbázis-terhelés vizsgálata. |
| `WatchdogChecksOverdue` | Van késő célpont 5 percig. | [Késő ellenőrzések](runbook-recovery.md#ellenorzesek-keses) |
| `WatchdogQueueBacklog` | A Redis sor hossza > 100 10 percig. | [Késő ellenőrzések](runbook-recovery.md#ellenorzesek-keses) |

A riasztások a Prometheus felületén jelennek meg. Alertmanager és külső értesítési rendszer nincs konfigurálva.

## Ismert korlátok

- A healthcheck kérések (`/healthz`, `/readyz`) is beleszámítanak az API sikerességi és késleltetési mutatókba. Kis forgalom mellett javíthatják az arányokat és a p95 értékét.
- Ha az API teljesen leáll, nem érkeznek kérések, ezért a hibaarány-riasztás nem feltétlenül jelez. Ezt az `up` metrika alapú riasztás fedi le.
- Az `overdue_targets` az ütemezés késését méri, a sorban várakozást nem. A várakozást a `queue_length` mutatja.
- Adatbázis-kiesés alatt az `overdue_targets` az utolsó ismert értéken maradhat.
- A Kubernetes környezetekben nincs Prometheus konfigurálva. A megfigyelhetőség a Docker Compose stackben működik. Ez tudatos egyszerűsítés: egy fős bemutatónál a Compose stack a megfigyelhetőség referencia-környezete, a Kubernetesen futó podok ugyanazt a kódot és ugyanazokat a metrikavégpontokat (`/metrics/`, `:9100/metrics`) adják. Kubernetesen a Prometheus és a Grafana (pl. kube-prometheus-stack) a Helm chartba illesztve lenne a következő lépés; ez nem készült el.
- A naplók strukturáltak (JSON, `request_id`), de naplóaggregáció nincs: a naplók a konténerekből (`docker compose logs`) olvashatók, a dashboardon nem jelennek meg. Az API hozzáférési naplója (uvicorn) feltehetően nem JSON-formátumú.
- Az Alertmanager nincs konfigurálva, a riasztások csak a Prometheus felületén látszanak; a tüzelő riasztásra futási bizonyíték nincs, a szabályokat a `promtool test rules` ellenőrzi (`evidence/obs-rules-test.txt`).
- A mért eredmények helyi, kis terhelésű környezetből származnak, ezért nem igazolják az éles terhelhetőséget.

## Mért eredmények

A mérés a helyi Docker Compose környezetben, 30 perces Prometheus értékelési ablakkal történt.

A mérés időpontja: 2026-12-12 21:16:25 UTC.

| SLI | Mért érték | SLO | Mérés ideje | Bizonyíték |
|---|---|---|---|---|
| API sikeresség | 100,000% | 99,5% | 2026-12-12 21:16:25 UTC | `evidence/slo-measurement.txt` |
| API p95 | 5 ms | < 500 ms | 2026-12-12 21:16:25 UTC | `evidence/slo-measurement.txt` |
| Frissesség | 100,000% | 99% | 2026-12-12 21:16:25 UTC | `evidence/slo-measurement.txt` |

### Mérési körülmények

- Környezet: helyi Docker Compose.
- Prometheus értékelési ablak: 30 perc.
- Generált forgalom: 0 kérés (`LOAD=0`).
- API sikeresség: 100,000%.
- API p95 válaszidő: 5 ms.
- Frissesség: 100,000%.

A mérés kis terhelés mellett, generált forgalom nélkül történt. Az API sikerességi arány és a p95 érték a rendelkezésre álló Prometheus adatokon alapul, ezért a mérés nem tekinthető terheléses tesztnek, és nem igazolja az éles környezetben várható teljesítményt.

A részletes mérési kimenet az `evidence/slo-measurement.txt` fájlban található.