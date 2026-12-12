# Az AI-használat szakmai dokumentációja

Ez a jelentés azt rögzíti, hol használtam AI-asszisztenst a Watchdog projektben, mit fogadtam el, mit javítottam, és **mivel ellenőriztem**. Minden állítás a repóban ellenőrizhető commitra, fájlra vagy kimenetre hivatkozik.

> A `[TÖLTSD KI: …]` jelölésű helyeken olyan adat áll, amelyet csak a szerző tud (eszköz neve, a futás linkje). A beadás előtt ezeket ki kell tölteni vagy törölni.

## 1. Eszközök és hatókör

| Mire | Eszköz |
|---|---|
| Kódváz, Helm chart, CI/CD workflow-k, dokumentációs vázak | [TÖLTSD KI: eszköz neve és verziója] |
| Hibakeresés, repository-átvilágítás, felhasználói folyamatok és a webhook-demó szkript megírása (2026-12-12) | Claude (Anthropic) chat |

**Amit nem bíztam az AI-ra:** a technológiai döntések indoklását (ADR-ek: FastAPI, Postgres, Redis-sor, Helm, idempotencia, SSRF), a környezetek kialakítását és a kiadási folyamat kipróbálását a saját gépemen (kind + Argo CD). Valós titkot nem adtam át az asszisztensnek, csak a `.env.example`-ben is szereplő helyi demóértékeket.

## 2. Mit javasolt az AI, és mit változtattam rajta

| # | Javaslat / állapot | Probléma, amit az ellenőrzés talált | Javítás | Bizonyíték |
|---|---|---|---|---|
| 1 | A release workflow az image buildjét a `services/api` könyvtárból indítja | A Dockerfile a repó gyökeréből másol (`COPY services/api/watchdog …`), ezért a build nem a megfelelő contextben futott | `BUILD_CONTEXT: .` és `DOCKERFILE: services/api/Dockerfile` | commit `7d7d2bf` |
| 2 | Argo CD Application sablonok `OWNER/REPO` helyőrzővel | A klaszter nem tudta szinkronizálni a nem létező repót | A valós repo URL beírása mindhárom környezetben | commit `fd03b32` |
| 3 | `aquasecurity/trivy-action@0.28.0` a SBOM- és vizsgálati lépésekben | A verziót rögzíteni kellett egy működő kiadásra | `@v0.36.0` mindhárom lépésben | commit `7424c6a` |
| 4 | Felhasználói folyamat leírása: „az API teszi a feladatot a Redis sorba” | A kód szerint az API csak a `targets` táblába ír, a sorba a worker ütemezője (`enqueue_due`) teszi a feladatot | A `docs/user-flows.md` a kódnak megfelelően lett átírva | `docs/user-flows.md`, 1. folyamat; `services/api/watchdog/worker.py` |
| 5 | `.env.example` a Grafana jelszó nélkül | A `make up-obs` egy korábbi állapotban tiszta környezetben hibára futott, mert a `GRAFANA_ADMIN_PASSWORD` kötelező volt, és a mintában nem szerepelt | Alapérték a compose fájlban (`${GRAFANA_ADMIN_PASSWORD:-admin-dev-only}`) és a változó felvétele a mintába | `docker-compose.observability.yml`, `.env.example` |

A 4–6. pontot az asszisztens átvilágítása találta meg, a javítás után a `make check-repo` lefut.

## 3. Hogyan ellenőriztem az AI által írt kódot és konfigurációt

1. **Automatizált tesztek valódi függőségekkel.** A tesztek Postgresszel és Redisszel futnak (`services/api/tests/conftest.py`), 70%-os lefedettségi küszöb mellett. Az idempotenciát (`test_end_to_end_and_idempotency`), a kettős sorba tevés tiltását (`test_no_double_enqueue`) és a csak állapotváltáskor küldött értesítést (`test_notify_only_on_transition`) külön teszt fedi. Kimenetek: `evidence/01-idempotency-test.txt`, `evidence/01-webhook-integration-test.txt`.
2. **A CI-kapu működésének bizonyítása szándékosan hibás kóddal.** A `58724b5` commit tudatosan elrontja a workert és a logikát: kiveszi a `next_check_at` frissítését, az `ON CONFLICT DO NOTHING` védelmet és a `should_notify` feltételét. A `09265ff` commit javít. Célja annak megmutatása, hogy az AI-tól vagy tőlem származó hibás változtatást a kapu megállítja, mielőtt a `main`-be kerül (PR #1, `ci-demo`). [TÖLTSD KI: a piros CI-futás linkje vagy képernyőképe]
3. **Statikus ellenőrzések.** Ruff, mypy, Helm lint, kubeconform (`-strict`), `promtool check rules` és `promtool test rules` mind a CI-ben futnak (`.github/workflows/ci.yml`).
4. **Biztonsági ellenőrzések.** Gitleaks a teljes historyn, Trivy fájlrendszer- és image-vizsgálat, SBOM (CycloneDX) mint release-artifact (`.github/workflows/release.yml`).
5. **Futó rendszeren végigpróbálva.** Compose smoke teszt (`scripts/smoke.sh`), mentés-visszaállítás próba (`scripts/restore-drill.sh`), Argo CD-s kiadás, visszavonás és drift-javítás (`evidence/gitops-07-rollback.txt`, `evidence/gitops-drift.txt`).
6. **Kódolvasás a kockázatos helyeken.** Az SSRF-védelmet (`logic.py`, ADR 0006), a sorba tétel és az adatbázis-írás sorrendjét (`enqueue_due`: előbb Redis, utána DB, a feldolgozás idempotens miatt) és a konténer-keményítést átolvastam, nem fogadtam el változatlanul.

## 4. Elvetett vagy módosított irányok

- **Újrapróbálás a webhookra:** nem épült be. Az értesítés egyszeri, hibánál `webhook failed` kerül a naplóba, és az állapot attól még mentődik. Az egy főre méretezett rendszerben ezt tudatos egyszerűsítésnek tekintem, a `docs/user-flows.md` 2. folyamata korlátként jelzi.
- **Alertmanager és külső értesítés:** nincs. A riasztások a Prometheusban látszanak (`docs/slo.md`).
- **Terraform/Ansible:** nincs. A klaszter (kind) és az Argo CD felhúzása `scripts/k8s-up.sh`, minden más deklaratív Helm-értékekkel és Argo CD Application objektumokkal, így nincs olyan infrastruktúra, amit külön IaC-eszköz kezelne.

## 5. Ismert korlátok, amelyeket az AI-segítség nem szüntetett meg

- DNS-rebinding a feloldás és a kapcsolódás között (`docs/security.md`); teljes védelemhez egress-szűrés kellene.
- A Redis nem tartós (ADR 0003), a Kubernetes környezetek adatbázisáról nincs automatikus mentés.
- A mért SLO-értékek (`docs/slo.md`, „Mért eredmények”) futtatás után töltendők ki.
- A tesztkészlet kicsi (5 fájl); a lefedettségi küszöb a számszerű védelem, de a határesetek száma korlátos.

## 6. Szabály a jövőre: a hibát a kapu fogja meg

A 6. hibát (idegen szöveg a `REPORT.md`-ben) a repository-ellenőrzés nem látta. A `scripts/check-repo.sh` kapjon egy sort, amely elbuktat, ha a jelentés nem a Watchdogról szól:

```sh
grep -q "Watchdog" REPORT.md || bad "a REPORT.md nem a Watchdog projektről szól"
```

## 7. Hogyan ellenőrizhető mindez

```bash
make check-repo        # repository-higiénia
make test && make lint # tesztek és statikus ellenőrzés
make obs-check         # riasztási szabályok és tesztjeik
git show 58724b5 09265ff 7d7d2bf fd03b32 7424c6a   # a fenti javítások
```