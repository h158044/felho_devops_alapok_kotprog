# Az AI-használat szakmai dokumentációja

Ez a jelentés azt rögzíti, hol használtam AI-asszisztenst a Watchdog projektben, mit fogadtam el, mit javítottam, és **mivel ellenőriztem**. Minden állítás a repóban ellenőrizhető commitra, fájlra vagy kimenetre hivatkozik.

## 1. Eszközök és hatókör

| Mire | Eszköz |
|---|---|
| Kódváz, Helm chart, CI/CD workflow-k, dokumentációs vázak | AI-asszisztens |
| Hibakeresés, repository-átvilágítás az értékelési szempontok szerint, felhasználói folyamatok és a webhook-demó szkript, biztonsági dokumentáció, a release és a CI összekötése, ez a jelentés (2026-12-12) | Claude (Anthropic) chat |

**Amit nem bíztam az AI-ra:** a technológiai döntések indoklását (ADR-ek: FastAPI, Postgres, Redis-sor, Helm, idempotencia, SSRF), a környezetek kialakítását és a kiadási folyamat kipróbálását a saját gépemen (kind + Argo CD). Valós titkot nem adtam át az asszisztensnek, csak a `.env.example`-ben is szereplő helyi demóértékeket.

**Az asszisztens korlátja:** a chatben dolgozó asszisztens nem futtatta a CI-t, a Docker-alapú teszteket, a Compose-stacket és a Kubernetes-bemutatót. Az általa végzett ellenőrzés statikus volt: `make check-repo`, ruff, ruff format, mypy, a workflow-k YAML-szintaxisa. A futási bizonyítékok (`evidence/`) a saját futtatásaimból származnak.

## 2. Mit javasolt az AI, és mit változtattam rajta

| # | Javaslat / állapot | Probléma, amit az ellenőrzés talált | Javítás | Bizonyíték |
|---|---|---|---|---|
| 1 | A release workflow az image buildjét a `services/api` könyvtárból indítja | A Dockerfile a repó gyökeréből másol (`COPY services/api/watchdog …`), ezért a build nem a megfelelő contextben futott | `BUILD_CONTEXT: .` és `DOCKERFILE: services/api/Dockerfile` | commit `7d7d2bf` |
| 2 | Argo CD Application sablonok `OWNER/REPO` helyőrzővel | A klaszter nem tudta szinkronizálni a nem létező repót | A valós repo URL beírása mindhárom környezetben | commit `fd03b32` |
| 3 | `aquasecurity/trivy-action@0.28.0` a SBOM- és vizsgálati lépésekben | A verziót rögzíteni kellett egy működő kiadásra | `@v0.36.0` mindhárom lépésben | commit `7424c6a` |
| 4 | Felhasználói folyamat leírása: „az API teszi a feladatot a Redis sorba” | A kód szerint az API csak a `targets` táblába ír, a sorba a worker ütemezője (`enqueue_due`) teszi a feladatot | A `docs/user-flows.md` a kódnak megfelelően lett átírva | `docs/user-flows.md`, 1. folyamat; `services/api/watchdog/worker.py` |
| 5 | `.env.example` a Grafana jelszó nélkül | A `make up-obs` tiszta környezetben hibára futott, mert a `GRAFANA_ADMIN_PASSWORD` kötelező volt, és a mintában nem szerepelt | Alapérték a compose fájlban (`${GRAFANA_ADMIN_PASSWORD:-admin-dev-only}`) és a változó felvétele a mintába | `docker-compose.observability.yml`, `.env.example` |
| 6 | A `README.md` és a `docs/user-flows.md` az `evidence/README.md` fájlra hivatkozott | A fájl nem létezett, a `make check-repo` elbukott (három hivatkozási hiba) | Az `evidence/README.md` létrehozása, a bizonyítékfájlok folyamatonkénti leírásával | `make check-repo` lefut; `evidence/README.md` |
| 7 | A `docs/security.md` biztonsági állításai | Nem létező `docs/evidence/gitleaks.txt` hivatkozás; „HIGH/CRITICAL esetén bukik” az image-re, pedig a kapu csak CRITICAL-ra áll le; a „pinelt base image” csak minor címkét jelent, digest nincs; a branch protection a repóból nem igazolható; a 0.1.5-ös image 9 javítható HIGH találata magyarázat nélkül maradt | A `docs/security.md` újraírása a tényleges viselkedés szerint (kapu, verziórögzítés táblázat, elfogadott kockázatok), a README és az `evidence/README.md` igazítása | `docs/security.md`, `evidence/02-trivy-scan.txt` |
| 8 | A `release.yml` a CI-tól függetlenül futott | Egy `v*` tag a tesztek lefutása nélkül is eljuthatott a dev és staging környezetbe | A `ci` job meghívja a `ci.yml`-t, a build job `needs: ci` | `.github/workflows/release.yml`, `docs/gitops.md` |

Az 5–8. pontot az asszisztens átvilágítása találta meg (az értékelési szempontok szerinti átnézés során), a javítás után a `make check-repo` lefut.

## 3. Hogyan ellenőriztem az AI által írt kódot és konfigurációt

1. **Automatizált tesztek valódi függőségekkel.** A tesztek Postgresszel és Redisszel futnak (`services/api/tests/conftest.py`), 70%-os lefedettségi küszöb mellett. Az idempotenciát (`test_end_to_end_and_idempotency`), a kettős sorba tevés tiltását (`test_no_double_enqueue`) és a csak állapotváltáskor küldött értesítést (`test_notify_only_on_transition`) külön teszt fedi. Kimenetek: `evidence/01-idempotency-test.txt`, `evidence/01-webhook-integration-test.txt`.
2. **A CI-kapu működésének bizonyítása szándékosan hibás kóddal.** A `58724b5` commit tudatosan elrontja a workert és a logikát: kiveszi a `next_check_at` frissítését, az `ON CONFLICT DO NOTHING` védelmet és a `should_notify` feltételét. A `09265ff` commit javít. Célja annak megmutatása, hogy az AI-tól vagy tőlem származó hibás változtatást a kapu megállítja, mielőtt a `main`-be kerül. A futás a GitHubon, a PR #1-en (`ci-demo`) megtekinthető.
3. **Statikus ellenőrzések.** Ruff, mypy, Helm lint, kubeconform (`-strict`), `promtool check rules` és `promtool test rules` mind a CI-ben futnak (`.github/workflows/ci.yml`). A kiadás ezeken is átmegy: a `release.yml` a CI sikere nélkül nem épít image-et.
4. **Biztonsági ellenőrzések.** Gitleaks a teljes historyn, Trivy fájlrendszer- és image-vizsgálat, SBOM (CycloneDX) mint release-artifact (`.github/workflows/release.yml`). Az eredmény értelmezése és az elfogadott kockázatok: `docs/security.md`.
5. **Futó rendszeren végigpróbálva.** Compose smoke teszt (`scripts/smoke.sh`), mentés-visszaállítás próba (`scripts/restore-drill.sh`, `evidence/flow3-restore-disaster.txt`), Argo CD-s kiadás, visszavonás és drift-javítás (`evidence/gitops-07-rollback.txt`, `evidence/gitops-drift.txt`).
6. **Kódolvasás a kockázatos helyeken.** Az SSRF-védelmet (`logic.py`, ADR 0006), a sorba tétel és az adatbázis-írás sorrendjét (`enqueue_due`: előbb Redis, utána DB, a feldolgozás idempotens miatt) és a konténer-keményítést átolvastam, nem fogadtam el változatlanul.

## 4. Elvetett vagy módosított irányok

- **Újrapróbálás a webhookra:** nem épült be. Az értesítés egyszeri, hibánál `webhook failed` kerül a naplóba, és az állapot attól még mentődik. Az egy főre méretezett rendszerben ezt tudatos egyszerűsítésnek tekintem, a `docs/user-flows.md` 2. folyamata korlátként jelzi.
- **Alertmanager és külső értesítés:** nincs. A riasztások a Prometheusban látszanak (`docs/slo.md`).
- **Terraform/Ansible:** nincs. A klaszter (kind) és az Argo CD felhúzása `scripts/k8s-up.sh`, minden más deklaratív Helm-értékekkel és Argo CD Application objektumokkal, így nincs olyan infrastruktúra, amit külön IaC-eszköz kezelne (ADR 0007).
- **Az image-kapu szigorítása HIGH-ra:** nem épült be. A base image javítható HIGH találatai miatt leállítaná a kiadást, ezért a kapu csak CRITICAL-ra áll le, a HIGH jelentésben szerepel (`docs/security.md`).

## 5. Ismert korlátok, amelyeket az AI-segítség nem szüntetett meg

- DNS-rebinding a feloldás és a kapcsolódás között (`docs/security.md`); teljes védelemhez egress-szűrés kellene.
- A Redis nem tartós (ADR 0003), a Kubernetes környezetek adatbázisáról nincs automatikus mentés.
- A mért SLO-értékek (`docs/slo.md`, „Mért eredmények”) forgalom nélkül (`LOAD=0`) készültek, ezért a 100%-os sikeresség nem terhelési bizonyíték.
- A tesztkészlet kicsi: négy tesztfájl, 23 tesztfüggvény (a paraméterezettek külön esetekkel). A lefedettségi küszöb a számszerű védelem, de a határesetek száma korlátos.
- A base image és a GitHub Actions nincs digestre rögzítve, és az image nincs aláírva (`docs/security.md`).

## 6. Szabály a jövőre: a hibát a kapu fogja meg

A jelentés kézzel írt szöveg, ezért tartalmi hibát (például idegen szöveget) a szokásos ellenőrzések nem látnak. A `scripts/check-repo.sh` ezért elbukik, ha a jelentés nem a Watchdogról szól.

## 7. Hogyan ellenőrizhető mindez

```bash
make check-repo        # repository-higiénia, beleértve a REPORT.md ellenőrzését
make test && make lint # tesztek és statikus ellenőrzés
make obs-check         # riasztási szabályok és tesztjeik
git show 58724b5 09265ff 7d7d2bf fd03b32 7424c6a   # az 1–3. és a CI-demo javítások
```