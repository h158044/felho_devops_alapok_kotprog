# Bizonyítékok

Ez a mappa a rendszer tényleges futási kimeneteit tartalmazza. A fájlok a három felhasználói folyamathoz ([docs/user-flows.md](../docs/user-flows.md)) és a követelményekhez vannak rendelve. A CI további bizonyítékot is ment artifactként (`e2e-evidence`, `test-results`, `security-<verzió>`).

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
| `02-trivy-scan.txt` | a `watchdog:0.1.5` image Trivy-vizsgálata (9 javítható HIGH, 0 CRITICAL; értelmezés: `docs/security.md`). A gitleaks-kimenet a CI-naplóban van, a repóban nincs |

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