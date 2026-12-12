# SLI, SLO és metrikák

Ez a dokumentum rögzíti, mit mérünk, mi számít elfogadhatónak, és mit teszünk, ha nem teljesül.
A számítások helye: `observability/rules.yml`, a tesztjeiké: `observability/tests/rules_test.yml`.

## Indítás

`make up-obs`, majd Prometheus: http://localhost:9090, Grafana: http://localhost:3000.
A szabályok ellenőrzése: `make obs-check`.

## Metrikák

| Metrika | Forrás | Jelentés |
|---|---|---|
| `http_requests_total{method,path,status}` | API `/metrics/` | kérések száma |
| `http_request_duration_seconds{path}` | API | válaszidő |
| `checks_total{result}` | worker `:9100/metrics` | elvégzett ellenőrzések |
| `queue_length` | worker | a Redis sor hossza |
| `overdue_targets` | worker | a 2x intervallumnál többet késő célpontok |

## SLI-k és SLO-k

Az értékelési ablak 7 nap, mert a helyi Prometheus ennyi adatot őriz.

| SLI | Definíció | SLO | Indoklás |
|---|---|---|---|
| API sikeresség | nem 5xx válaszok aránya (`/metrics` nélkül) | 99,5% | egy példány helyben, a rövid újraindítás belefér |
| API késleltetés | p95 válaszidő | 500 ms alatt | az API csak adatbázist ír és olvas, a lassú lekérés a workerben fut |
| Frissesség | az idő aránya, amikor `overdue_targets == 0` | 99% | ez a felhasználói érték: az ellenőrzés időben megtörténik |

Hibakeret: 0,5% hibás kérés. Ha elfogy, új funkció helyett megbízhatósági javítás következik.

## Riasztások

| Riasztás | Feltétel | Teendő (runbook) |
|---|---|---|
| `WatchdogApiDown` | API scrape sikertelen 2 percig | [API nem elérhető](runbook-recovery.md#api-nem-elerheto) |
| `WatchdogWorkerDown` | worker scrape sikertelen 2 percig | [Worker nem fut](runbook-recovery.md#worker-nem-fut) |
| `WatchdogApiErrorBudgetFastBurn` | hibaarány > 7,2% (5 perc és 1 óra) | [Magas hibaarány](runbook-recovery.md#api-hibaarany-nagy) |
| `WatchdogApiErrorBudgetSlowBurn` | hibaarány > 3% (30 perc és 6 óra) | [Magas hibaarány](runbook-recovery.md#api-hibaarany-nagy) |
| `WatchdogApiLatencyHigh` | p95 > 500 ms 10 percig | naplók és adatbázis-terhelés vizsgálata |
| `WatchdogChecksOverdue` | van késő célpont 5 percig | [Késő ellenőrzések](runbook-recovery.md#ellenorzesek-keses) |
| `WatchdogQueueBacklog` | 100-nál hosszabb sor 10 percig | [Késő ellenőrzések](runbook-recovery.md#ellenorzesek-keses) |

A riasztások a Prometheus felületén látszanak; Alertmanager és külső értesítés nincs.

## Ismert korlátok

- A healthcheck kérések (`/healthz`, `/readyz`) is beleszámítanak, kis forgalomnál javítják az arányt és a p95-öt.
- Ha az API teljesen leáll, nincs kérés, ezért ezt az `up` riasztás fedi le, nem a hibaarány.
- Az `overdue_targets` az ütemezés késését méri, a sorban várakozást nem; azt a `queue_length` mutatja.
- Adatbázis-kiesés alatt az `overdue_targets` az utolsó értéken marad.
- A Kubernetes környezetekben nincs Prometheus, a megfigyelhetőség a Compose stackben működik.

## Mért eredmények

Kitöltendő futtatás után (`make up-obs`, `make smoke`, néhány perc várakozás).

| SLI | Mért érték | Mérés ideje | Bizonyíték |
|---|---|---|---|
| API sikeresség | | | |
| API p95 | | | |
| Frissesség | | | |