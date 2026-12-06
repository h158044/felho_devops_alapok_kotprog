# Szakmai jelentés – Challenge 6

> Minden állítás a repositoryba másolt `evidence/` fájlokra hivatkozik. Ahol a bizonyíték csak közvetett (a konfigurációs fájlok tartalma nincs a csomagban, csak a hash-ük), ott ezt külön jelzem.

## 1. Reprodukció és mérési környezet

**Forrásállapot.** A hibás induló állapotot az `evidence/acceptance-before.json` rögzíti (2026-12-04T18:34:42Z), a javítottat az `evidence/acceptance-after.json` (19:11:29Z). A forrás-hash-ek összevetése szerint pontosan három fájl változott:

| Fájl | Előtte (sha256 eleje) | Utána |
|---|---|---|
| `config/runtime.json` | `6187dd3d4416` | `a11e50eaaf98` |
| `observability/prometheus.yml` | `00c781595bac` | `8545d14df0aa` |
| `observability/rules.yml` | `f7ce6e5676c2` | `5f5251c3dee6` |

Az alkalmazáskód (`app/*`), a Dockerfile, a `tooling/*` és a `policy/contract.json` hash-e változatlan, vagyis a hiba konfigurációs/megfigyelhetőségi, nem kódhiba.

**Környezet.** Docker Compose-os lab, szolgáltatások: `api-a`, `api-b` (mindkettő `c6-api`, :8080), `catalog`, Prometheus (2 s scrape- és szabályértékelési intervallum), Tempo, valamint a `c6.sh` indítóscript. Bootstrap: `evidence/01-bootstrap.txt` (`READY c6-13c78b5b002d`). A futó konfiguráció: `evidence/runtime.json` (`release: candidate`, `api_timeout_ms: 20`, `pool_size: 8`, `catalog_url: http://catalog:8080`).

**Parancsok és terhelés.** A `c6.sh` parancssorait a csomag nem tartalmazza (csak a kimeneteket), ezért pontos paraméterezést nem állítok; a kimenetek: `01-bootstrap.txt` → `02-observe.txt` (`.local/observations/before`) → `03-load.txt` → `08-acceptance.txt`. Terhelés: **1176 kérés, ebből 0 sikeres** (`evidence/03-load.txt`). Az acceptance üzleti próbája párhuzamos `GET /orders/{id}` kéréseket küld mindkét replikára (`evidence/client.json`).

**Tünetek (előtte).**
1. Minden üzleti kérés `503 catalog_timeout`, kb. 0,34 s válaszidővel (`evidence/client.json`, `evidence/api-a.log`, `api-b.log`). A `/metrics` szerint mindkét replikán `status="200"` = 0, `status="503"` = 12 (`api-a-metrics.txt`, `api-b-metrics.txt`).
2. A Prometheus `api-b:8089`-et scrape-eli: `health: down`, `connection refused` (`evidence/targets.json`). Az API ténylegesen a 8080-on szolgál (`service_started … port 8080`, `api-a.log`).
3. `TelemetryMissing` riasztás tüzel (`evidence/alerts.json`, `rules.json`).
4. A számszerű szerződés is sérül (`evidence/acceptance-promql.txt`): `c6:request_rate` várt 4 (kérés/s), kapott 240 (és 48); `c6:error_ratio` várt 0,25, kapott 0,00417; a `UserErrors` riasztás a „weighted” fixture-nél nem tüzelt.
5. Acceptance: mind a négy csoport FAIL (`evidence/08-acceptance.txt`).

## 2. Hipotézisek és kiváltó ok

**A három réteg kapcsolata.** (1) *Alkalmazás*: az `api` hívja a `catalog` szolgáltatást időkorláttal. (2) *Függőség*: a `catalog` mesterségesen 80 ms-ot késleltet (`c6.delay_ms: 80` a catalog span-ben, `acceptance-trace-after.json`), és mindig 200-zal válaszol (`evidence/catalog.log`: 12 kérés, mind `200 ok`). (3) *Megfigyelhetőség*: Prometheus scrape + recording/alert szabályok + Tempo/log korreláció.

**Kiváltó okok (három, egymástól függetlenül hibás réteg):**

* **A. Túl szoros API→catalog időkorlát.** `api_timeout_ms = 20` < 80 ms catalog-késleltetés, ezért *minden* hívás időtúllépés. Bizonyíték: a catalog oldalon minden kérés sikeres (200), az API oldalon ugyanezek 503 `catalog_timeout`; az utána-állapot trace-ében `c6.timeout_ms = 500` mellett a catalog span 80,9 ms, a teljes kérés 84,6 ms és 200 (`acceptance-trace-after.json`).
* **B. Rossz scrape cél.** `api-b:8089` helyett `api-b:8080` kell (`targets.json` vs `targets-after.log`). Emiatt az egyik replika metrikái hiányoznak.
* **C. Hibás mérési szabályok.** `c6:request_rate` nyers `sum(counter)` volt (kumulatív darabszám, nem ráta → 600 az `evidence/04-query-request_rate.json`-ban), `c6:error_ratio` nevezője szintén nyers számláló volt (`rules.json`), ezért a hányados értelmetlen skálájú.

**Mely megfigyelés bizonyítja az okot?** A trace/napló pár ugyanazzal a `trace_id`-vel (`558cbfdf…`): az API 503 `catalog_timeout`-ot logol (113,39 ms), a catalog ugyanazt a kérést 80,62 ms alatt sikeresen kiszolgálta (`evidence/trace-log-pair.txt`). Tehát a catalog működik, a hiba az API időkorlátjában van. Javítás után ugyanez a pár (`58e239cb…`) 200/200, 85,4 ms / 81,4 ms (`trace-log-pair-after.txt`).

**Kizárt alternatív magyarázatok.**
* *Catalog leállt/hibás*: kizárva, mert minden catalog-kérés 200 (`catalog.log`).
* *Hálózati hiba/kapcsolat megtagadva az API felé*: kizárva, a hibakód `catalog_timeout`, nem kapcsolódási hiba; a `connection refused` csak a Prometheus→`api-b:8089` útvonalon van.
* *Egyetlen rossz replika*: kizárva, mindkét replika 12/12 503 (`api-a-metrics.txt`, `api-b-metrics.txt`).
* *Kevés kapcsolat/pool*: a `pool_size: 8` az egyetlen kérésre is hibát okozó időkorlát miatt nem magyarázza a 100%-os hibát; **korlát:** a pool értékét nem változtattam, és azt, hogy az utána-fájlban is 8-e, a csomagból nem tudom ellenőrizni.

**Miért nem elég a health végpont vagy az `up`?** Az `up` csak azt mondja, hogy a scrape sikerült: a `07-query-up.json` szerint `api-a:8080` `up=1`, miközben 100%-ban 503-at adott. A health végpont a folyamat életét méri, nem azt, hogy a függőségen át üzletileg működik-e a `/orders/{id}`. Fordítva: `api-b` `up=0` volt, miközben a folyamat élt (rossz port). Egyik jelzés sem helyettesíti a hibaarány- és késleltetésmérést, és az `up` sem a forgalom hibáját mutatja.

## 3. Minimális javítás és mérnöki döntés

**Változtatás** (a három módosult fájl; a diff-et a csomag nem tartalmazza, a tartalmat az alábbi bizonyítékokból rekonstruáltam, ezért ezt következtetésként jelzem):

1. `config/runtime.json`: `api_timeout_ms` 20 → **500** (a trace attribútum `c6.timeout_ms=500` igazolja az új értéket).
2. `observability/prometheus.yml`: az `api-b` target `:8089` → **`:8080`** (`targets-after.log`).
3. `observability/rules.yml` (`rules-after.json` szerint):
   * `c6:request_rate = sum(rate(c6_http_requests_total{job="orders",route="/orders/{id}"}[20s]))`
   * `c6:error_ratio = sum(rate(…status=~"5.."[20s])) / sum(rate(…[20s]))`
   * `c6:p95_seconds` változatlan (`histogram_quantile(0.95, sum by (le) (rate(…_bucket[20s])))`).

**Miért elegendő és biztonságos?**
* *Időkorlát:* 500 ms jóval a 80 ms catalog-késleltetés fölött van (a mért teljes kérés ~85 ms, acceptance p95 ≈ 0,32 s a kliens oldalon), ugyanakkor véges marad, így a valódi catalog-leállás továbbra is gyorsan hibát ad, nem lóg örökké. Nem vezettem be újrapróbálást vagy időkorlát nélküli hívást, mert az megsokszorozná a terhelést hiba esetén. **Korlát:** az 500 ms-ot nem érzékenységvizsgálattal optimalizáltam; a 80 ms-os késleltetés a lab rögzített paramétere.
* *Mértékegység:* a `request_rate` kérés/másodperc (`rate()`), az `error_ratio` dimenziótlan arány 0–1 között, a `p95` másodperc (a histogram `_seconds` bucket-jei). A nyers számláló összegzése kumulatív, újraindításra érzékeny érték, riasztáshoz alkalmatlan; ezért volt 600 vagy 240 a várt 4 helyett.
* *Mérési scope:* `job="orders"` és `route="/orders/{id}"` szűrés: csak az üzleti útvonal számít, a `/metrics`, health stb. nem hígítja az arányt. Az `instance` címkét `sum`-mal összevonom, a szolgáltatás egészére számolunk.
* *Forgalmi súlyozás:* az arány = (összes 5xx ráta) / (összes kérés ráta), tehát forgalommal súlyozott. Az „átlag az instance-ok arányaiból” félrevezetne, ha a két replika forgalma eltér (a `weighted` fixture pont ezt ellenőrzi: várt 0,25). A 20 s-os ablak 2 s scrape mellett ~10 mintát ad, elég a `rate()`-hez, de elég rövid a gyors észleléshez.
* *Adathiány kezelése:* forgalom nélkül az `error_ratio` és a `p95` `NaN` (0/0, üres histogram), nem 0: a `NaN > 0.2` hamis, így üres adat nem riaszt hamisan, de nem is „egészséges 0”-nak látszik (`05-query-error-ratio-after.txt`, `06-query-p95-after.txt`, terhelés nélkül). A `UserErrors` kiegészítő feltétele `c6:request_rate > 0.1`, hogy elhanyagolható forgalomnál egyetlen hiba ne riasszon. A teljes adatkiesést a független `TelemetryMissing` fedi (`sum(up{job="orders"}) < 2 or absent(up{job="orders"})`), így a `NaN` miatti „csend” nem rejt el leállt scrape-et.

## 4. Előtte–utána ellenőrzés

| Ellenőrzés | Előtte | Utána | Forrás |
|---|---|---|---|
| Üzleti válasz | 1176 kérésből 0 OK; 503 `catalog_timeout` | 948/948 OK (`02-load-after.txt`); acceptance: 24 kérés, p95 0,322 s | `03-load.txt`, `02-load-after.txt`, `client(-after).json`, `acceptance-business(-after).json` |
| Naplók | api-a 7 + api-b 10 db 503, catalog 12 db 200 | api-a 250, api-b 245, catalog 252, **mind 200 ok** | `*.log`, `*-after.log` |
| Trace/napló korreláció | `558cbfdf…`: API 503 (113 ms) ↔ catalog 200 (81 ms) | `58e239cb…`: API 200 (85 ms) ↔ catalog 200 (81 ms), azonos `trace_id` | `trace-log-pair(-after).txt`, `acceptance-trace-after.json` |
| Adatgyűjtés | `api-b:8089` down, `up=0` | mindkét target `up`, `lastError` üres | `targets.json`/`targets-after.log`, `07-query-up(-after)` |
| Numerikus mérés | `request_rate`=600 / 240, `error_ratio`=0,0042 (várt 0,25) | `acceptance-promql`: **SUCCESS** (7 fixture + promtool) | `acceptance-promql(-after).txt`, `rules(-after).json` |
| Riasztás és megszűnés | `TelemetryMissing` tüzel; `UserErrors` nem tüzelt a fixture-nél | kiesés alatt `UserErrors` **firing**, helyreállás után `[]` | `alerts.json`, `acceptance-alert-fault-after.json`, `acceptance-alert-recovered-after.json` |
| Acceptance | 4/4 FAIL | 4/4 PASS | `08-acceptance(-after).txt`, `acceptance-*.json` |

**Értelmezés.** A javítás előtti és utáni állapot forrás-hash-einek különbsége pontosan a három módosított fájl, így az eredmény a változtatáshoz köthető, nem a környezet véletlenéhez. Az `acceptance-after.json` `live-alert` eredménye (`outage: firing`, `recovery: inactive`) a riasztás tüzelését és megszűnését egyaránt bizonyítja. A „megismételt apply” bizonyítéka az `evidence/01-apply-after.txt` (`READY – konfiguráció alkalmazva; a mérési ablak újra feltöltődik`) és az utána újra lefuttatott acceptance (`08-acceptance-after.txt`).

**Az ellenőrzés korlátai.**
* Az utána-állapotban a `04/05/06 …-after.txt` lekérdezések *terhelés nélküli* idő pontot mutatnak (`request_rate` 0, `error_ratio`/`p95` NaN), ezért önmagukban nem bizonyítják a helyes értéket; a számszerű bizonyíték az acceptance fixture-ök (promtool) PASS eredménye és a `rules-after.json`.
* A `p95_seconds` élő, terhelés alatti értékét külön nem rögzítettem a Prometheus oldalon; a 0,322 s a kliens oldali mérés.
* A lab szintetikus (fix 80 ms késleltetés, kis kérésszám), nem igazol produkciós kapacitást; a ~20 s-os ablak zajos kis forgalomnál.
* Az újra-apply idempotenciáját egyetlen ismétléssel láttam, nem többszörös futással.
* A konfigurációs fájlok tényleges tartalma nincs a csomagban (csak hash); a javítás pontos diffje a repository history-ból ellenőrizendő.

## 5. AI és saját ellenőrzés
Javaslat: a prometheus.yml-ben az api-b target portja 8089 helyett 8080 legyen.

Miért fogadtam el. Három, egymástól független megfigyelés alapján, nem az AI állítása miatt:

A Prometheus szerint api-b:8089 down, connection refused. Ez rossz portot jelent, nem időtúllépést vagy alkalmazáshibát (targets.json).
Az API service_started, port: 8080 naplót ír, és az api-a ugyanitt sikeresen scrape-elhető (api-a.log, targets.json). Az api-b ugyanaz az image, és a /metrics kimenete megvan (api-b-metrics.txt).
A javítás után api-b:8080 up, up=1 mindkét példányra, és a telemetry acceptance FAIL-ből PASS lett (targets-after.log, 07-query-up-after.txt, 08-acceptance-after.txt).

Mit zár ki. Azt, hogy az api-b leállt: a folyamat élt, a 12 db 503 kérését kiszolgálta (api-b.log). Az up=0 csak a scrape elérhetőségét mérte.

Miért biztonságos. Csak a port változik, a címkék és a 2 s-os scrape-beállítás nem, és az üzleti forgalmat nem érinti. Visszafordítható, a hatás a /api/v1/targets-en azonnal látszik. Javítás után a TelemetryMissing inaktív (rules-after.json), és a mérés mindkét replikát lefedi, ami a forgalmi súlyozás előfeltétele.