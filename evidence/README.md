# Bizonyítékok

Ez a mappa a rendszer tényleges futási kimeneteit tartalmazza. A fájlok a három felhasználói folyamathoz ([docs/user-flows.md](../docs/user-flows.md)) és a követelményekhez vannak rendelve. A `ci/`, `ci-runs.txt` és a biztonsági fájlok a GitHub Actions kimenetei, a többi a helyi futtatásokból származik. A CI artifactjai (`e2e-evidence`, `test-results`, `security-<verzió>`) idővel lejárnak, ezért a fontosabbak másolata ebben a mappában van.

## 1. folyamat: célpont felvétele és ellenőrzése, helyi működés

| Fájl | Mit igazol |
|---|---|
| `01-local-system-start.txt` | a rendszer helyi indítása (`make up`) |
| `01-running-containers.txt` | futó konténerek (api, worker, postgres, redis) |
| `01-api-health.txt` | az API egészségellenőrzése |
| `01-api-functional-test.txt` | érvénytelen kérés 422, érvényes kérés 201 |
| `01-background-worker.txt` | a háttér-worker feldolgozza az ellenőrzéseket |
| `01-persistent-storage.txt` | tartós tárolás (volume) |
| `01-persistence-after-restart.txt` | az adat újraindítás után is megvan |
| `01-idempotency-test.txt` | idempotens feldolgozás tesztje |

## 2. folyamat: állapotváltás és webhook-értesítés

| Fájl | Mit igazol |
|---|---|
| `01-webhook-integration-test.txt` | webhook integrációs teszt |
| `flow2-webhook-demo.txt` | a `scripts/demo-webhook.sh` kimenete (`down`, majd `up` értesítés) |

## 3. folyamat: adatvesztés és helyreállítás

| Fájl | Mit igazol |
|---|---|
| `flow3-restore-disaster.txt` | katasztrófa-próba: mentés, séma törlése, visszaállítás, füstpróba, mért RTO/RPO |

## Biztonság

| Fájl | Mit igazol |
|---|---|
| `02-trivy-scan.txt` | a `watchdog:0.1.5` image Trivy-vizsgálata (9 javítható HIGH, 0 CRITICAL; értelmezés: `docs/security.md`) |
| `trivy-0.1.7.txt` | a `ghcr.io/h158044/watchdog:0.1.7` image Trivy-jelentése (debian 13.8: 9 HIGH, 0 CRITICAL; a Python-csomagokban 0 találat). Ugyanaz a 9 találat (glibc, openssl, zstd), mint a 0.1.5-nél |
| `sbom-0.1.7.cdx.json` | a 0.1.7 image CycloneDX 1.6 SBOM-ja (122 komponens), a Release futás (`49015281269`) kimenete |
| `gitleaks.txt` | gitleaks v8.21.2, a teljes git history vizsgálata: 36 commit, nincs találat (helyi futtatás, 2026-12-13) |

## GitOps (Argo CD, Kubernetes)

| Fájl | Mit igazol |
|---|---|
| `gitops-setup.txt` | az Argo CD telepítése és a környezetek beállítása |
| `gitops-01-argocd-applications.txt` | az Argo CD alkalmazásai |
| `gitops-02-pods-dev.txt`, `gitops-03-pods-staging.txt`, `gitops-04-pods-prod.txt` | a podok környezetenként |
| `gitops-05-image-tagek.txt`, `gitops-06-ci-values-tagek.txt`, `gitops-08-tagek.txt` | image-címkék és CI-értékek |
| `gitops-07-rollback.txt` | hibás verzió visszavonása (`git revert`) |
| `gitops-09-curl-dev.txt`, `gitops-10-curl-prod.txt`, `gitops-11-curl-hibas-dev.txt` | elérhetőség a környezetekben, hibás kérés |
| `gitops-12-release-0.1.6-argocd.txt`, `gitops-13-image-tagek-0.1.6.txt` | kiadás (0.1.6) és promóció |
| `gitops-drift.txt` | eltérés (drift) felismerése és önjavítás |

## Automatikus ellenőrzések (CI)

| Fájl | Mit igazol |
|---|---|
| `ci-runs.txt` | a `gh run list` kimenete: a `main` utolsó öt `Watchdog CI` futása sikeres, valamint a Release futások (v0.1.3 és v0.1.4 sikertelen, v0.1.5–v0.1.7 sikeres) |
| `ci/ci-demo-runs.txt` | a szándékosan hibás kód (`demo: szandekosan hibas worker es logic`) bukott CI-futása, majd a javítás és a zöld pull request futása; a részletes napló nincs a repóban |
| `ci/test-results/junit.xml` | a CI tesztjei: 52 teszteset, 0 hiba, 0 kihagyott |
| `ci/test-results/coverage.xml` | a CI lefedettségi jelentése: 88,1% (244 sorból 215 fedett), a küszöb 70% |
| `ci/e2e/smoke.txt` | a Compose füstpróba a CI-ben (API → Postgres → Redis → worker → Postgres → API) |
| `ci/e2e/restore-verify.txt`, `ci/e2e/restore-disaster.txt` | a nem romboló és a romboló helyreállítási próba a CI-ben (RTO 8 mp) |
| `ci/e2e/prometheus-rules.json`, `ci/e2e/prometheus-targets.json`, `ci/e2e/api-metrics.txt` | a Prometheus-szabályok és scrape-célpontok, valamint az API metrikái a futó stackből |
| `ci/e2e/compose-logs.txt` | a Compose-szolgáltatások naplói a futás végén |

## Egyéb mérések és korábbi próbák

| Fájl | Mit igazol |
|---|---|
| `obs-rules-test.txt` | a `promtool check rules` és `promtool test rules` eredménye (15 szabály) |
| `slo-measurement.txt` | az SLI-k mérése a helyi Prometheusból, generált forgalom nélkül (`LOAD=0`, `docs/slo.md`) |
| `sli-meres.txt` | korábbi, egyszerű SLI-mérés (2026-12-12 20:38) a helyi Prometheusból |
| `recovery-drill-verify.txt`, `recovery-drill-disaster.txt` | a helyreállítási próba korábbi (2026-12-11/12) kimenetei; a folyamat 3. bizonyítéka a `flow3-restore-disaster.txt` |

## Korlátok

- A `v0.1.7` Release futás (1 p 14 mp) rövidebb egy teljes CI-futásnál, ezért feltehetően még a `ci.yml` meghívása előtti workflow-változattal készült. A `security`-fájlok így a kiadási kaput nem bizonyítják; a kapu hatását a jelenlegi `release.yml` és a `main` zöld CI-futásai mutatják.
- A `ci-demo` bukott futásának részletes naplója nincs a repóban, csak a futások listája.
- A `slo-measurement.txt` mérése forgalom nélkül készült, a CI-pillanatképek pedig egy rövid, kis terhelésű futásból származnak, ezért egyik sem terhelési bizonyíték.