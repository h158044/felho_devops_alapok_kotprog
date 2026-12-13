# GitOps folyamat (Helm + Argo CD + GitHub Actions)

Ez a dokumentum a Watchdog szolgáltatás GitOps alapú telepítését írja le: hogyan jut el egy kiadás a `git tag`-től a futó podokig dev, staging és prod környezetben.

## 1. Áttekintés

A Git a single source of truth. A klaszter állapotát az Argo CD a Git repóból olvassa, kézzel nem módosítunk a klaszteren.

```mermaid
flowchart LR
    A[git tag vX.Y.Z + push] --> B[Release workflow]
    B --> CI[ci.yml: tesztek, vizsgálatok, e2e]
    CI --> C[Docker image build]
    C --> D[(GHCR: watchdog:X.Y.Z)]
    D --> S[Trivy jelentés, SBOM, biztonsági kapu]
    S --> E[Bot commit: dev/staging tag átírása]
    E --> F[Argo CD észleli a változást]
    F --> G[watchdog-dev / watchdog-staging auto sync]
    H[Promote to prod workflow] --> I[PR: prod.yaml tag]
    I --> J[Merge]
    J --> K[Argo CD: watchdog-prod kézi sync]
```

Röviden:

1. Tag push (`v*`) elindítja a **Release** workflow-t.
2. A workflow megépíti az image-et, feltölti a GHCR-be (`ghcr.io/<felhasználó>/watchdog:<verzió>`, a `v` előtag nélkül), majd biztonsági vizsgálatot futtat.
3. Sikeres vizsgálat után a workflow visszacommitolja a `main` ágra a dev és staging `ci-values` fájl új tagjét.
4. Az Argo CD érzékeli a Git változását, és automatikusan szinkronizálja a dev és staging környezetet.
5. Prodba a **Promote to prod** workflow-val, pull requesten keresztül kerül az új verzió.

## 2. Repó szerkezet

| Útvonal | Tartalom |
|---|---|
| `deploy/chart/` | Helm chart (`Chart.yaml`, `values.yaml`) |
| `deploy/chart/templates/` | `api.yaml`, `worker.yaml`, `migrate-job.yaml`, `postgres.yaml`, `redis.yaml` |
| `deploy/chart/ci-values/` | Környezetenkénti értékek: `dev.yaml`, `staging.yaml`, `prod.yaml` (itt van az image tag) |
| `deploy/argocd/` | Argo CD Application objektumok: `app-dev.yaml`, `app-staging.yaml`, `app-prod.yaml` |
| `scripts/k8s-up.sh` | kind klaszter és Argo CD felhúzása |
| `.github/workflows/` | `ci.yml`, `release.yml`, `promote-prod.yml` |
| `evidence/` | Futási bizonyítékok |

## 3. Környezetek

| Környezet | Namespace | Values fájl | Argo Application |
|---|---|---|---|
| dev | `watchdog-dev` | `ci-values/dev.yaml` | `watchdog-dev` |
| staging | `watchdog-staging` | `ci-values/staging.yaml` | `watchdog-staging` |
| prod | `watchdog-prod` | `ci-values/prod.yaml` | `watchdog-prod` |

- Mindhárom Application ugyanazt a chartot (`deploy/chart`) használja a `main` ágról (`targetRevision: main`), a különbséget a values fájl adja.
- Dev és staging: automatikus szinkron (`prune`, `selfHeal`, `CreateNamespace=true`).
- Prod: a promóció PR-ral történik, a szinkron kézi indítású (lásd 5. fejezet).
- Replikák: dev 1 API és 1 worker, staging 2 API és 1 worker, prod 3 API és 2 worker (PodDisruptionBudgettel).
- Az aktuális image tag környezetenként a `ci-values/<env>.yaml` fájlban van; a `values.yaml`-ban csak helyőrző áll.

## 4. Workflow-k

### `ci.yml` (Watchdog CI)
Minden pushra és pull requestre fut: lint, mypy, tesztek 70%-os lefedettségi küszöbbel, gitleaks, Trivy, repository-ellenőrzés, Helm lint, kubeconform, Prometheus-szabálytesztek, majd Compose füstpróba és helyreállítási próba.

### `release.yml` (Release)
- Trigger: `v*` tag push.
- Első lépés: a `ci` job meghívja a `ci.yml`-t (`workflow_call`) a tag commitján; a build job `needs: ci`, ezért hibás CI mellett nem épül image és nem íródik át egyik környezet tagje sem.
- Lépések: GHCR login, image build és push (context: repó gyökere, Dockerfile: `services/api/Dockerfile`), Trivy-jelentés, CycloneDX SBOM (mindkettő artifactként), biztonsági kapu (javítható CRITICAL sebezhetőség esetén leáll), végül a `dev.yaml` és `staging.yaml` `image.tag` értékének átírása (`yq`), commit és push.
- A verzió a tagből jön a `v` nélkül (pl. `v0.1.7` → `0.1.7`).

### `promote-prod.yml` (Promote to prod)
- Trigger: kézi (`workflow_dispatch`), bemenet: a tag (pl. `v0.1.7`).
- Ellenőrzi a tag formátumát és létezését, átírja a `prod.yaml` tagjét, külön branchre commitol (`promote/prod-<verzió>`), és pull requestet nyit a `main` felé.
- A merge után az Argo CD a `main` új állapotát látja.

### Szükséges GitHub beállítások
- Settings → Actions → General → Workflow permissions: **Read and write permissions**.
- Ugyanott: **Allow GitHub Actions to create and approve pull requests**.
- A GHCR csomag (`watchdog`) legyen **Public**, különben a klaszter nem tudja letölteni az image-et (vagy `imagePullSecret` kell).

## 5. Használat

### Klaszter indítása
Előfeltételek: `docker`, `kind`, `kubectl`, `openssl`.

```bash
make k8s-up
```

A script létrehozza a kind klasztert, telepíti az Argo CD-t, a titkokat (`watchdog-secrets`) és az Application objektumokat. Az Argo a Git repóból dolgozik, ezért a helyi módosításokat előbb pusholni kell.

### Új kiadás
A verziószám legyen nagyobb a legutóbbi tagnél (`git tag`):

```bash
git pull --rebase origin main
git tag v0.1.8
git push origin v0.1.8
```

Ezután az Actions fülön a **Release** futást kell figyelni. A bot commit után a dev és staging automatikusan frissül.

### Állapot ellenőrzése
```bash
kubectl -n argocd get applications
kubectl -n watchdog-dev get pods
kubectl -n watchdog-dev port-forward svc/watchdog-api 8000:8000
```

Egy másik terminálban:

```bash
curl -X POST localhost:8000/targets -H 'content-type: application/json' \
  -d '{"url":"https://example.com","interval_s":10}'
```

### Prod promóció
1. GitHub → Actions → **Promote to prod** → Run workflow → tag megadása.
2. A megnyíló pull requestet (`Promote <verzió> to prod`) mergelni kell.
3. Szinkron az Argo CD-ban:
   ```bash
   git pull --rebase origin main
   kubectl -n argocd annotate application watchdog-prod argocd.argoproj.io/refresh=hard --overwrite
   kubectl -n argocd patch application watchdog-prod --type merge -p '{"operation":{"sync":{}}}'
   kubectl -n watchdog-prod get pods
   ```
   (vagy az Argo UI-ban Sync: `kubectl -n argocd port-forward svc/argocd-server 8080:443`)

### Visszaállítás
```bash
git revert <a verziót emelő commit>
git push
```

A dev és staging automatikusan visszaáll, a prod kézi Sync-et igényel. Az adatbázissémát ez nem állítja vissza.

## 6. Bizonyítékok

Az `evidence/` mappában található fájlok:

| Fájl | Mit igazol |
|---|---|
| `gitops-01-argocd-applications.txt` | Mindhárom Application `Synced` és `Healthy` (a rögzítés időpontjában) |
| `gitops-02-pods-dev.txt`, `gitops-03-pods-staging.txt`, `gitops-04-pods-prod.txt` | A podok futnak mindhárom környezetben |
| `gitops-05-image-tagek.txt` | A környezetek image tagje a rögzítés időpontjában |
| `gitops-06-ci-values-tagek.txt` | A `ci-values` fájlok tagjei a rögzítés időpontjában |
| `gitops-07-rollback.txt` | Rollback és visszaállás Git reverttel |
| `gitops-08-tagek.txt` | Kiadási tagek |
| `gitops-09-curl-dev.txt`, `gitops-10-curl-prod.txt` | Az API válaszol dev és prod környezetben |
| `gitops-12-release-0.1.6-argocd.txt`, `gitops-13-image-tagek-0.1.6.txt` | A 0.1.6 kiadás az Argo CD-ban és az image-címkék környezetenként (promóció) |
| `gitops-setup.txt` | Az Argo CD telepítése és a környezetek beállítása |
| `ci-runs.txt` | A Release és CI futások listája (a kiadási lánc sikeres és sikertelen futásai) |
| `gitops-11-curl-hibas-dev.txt` | Hibás kérésre 422 válasz |
| `gitops-drift.txt` | A selfHeal visszaállítja a kézi módosítást |

## 7. Tapasztalatok és hibaelhárítás

| Hiba | Ok | Megoldás |
|---|---|---|
| Az Application `Unknown`, `authentication required` | Az Application `repoURL` értéke placeholder (`OWNER/REPO`) volt | URL javítása a `deploy/argocd/app-*.yaml` fájlokban, majd `kubectl apply -f`, mert a `git push` önmagában nem frissíti a klaszterben lévő objektumot |
| Release build: `alembic.ini not found` | A Dockerfile a repó gyökeréből másol, de a build context `services/api` volt | `context: .` és `file: services/api/Dockerfile` |
| A tag push után nem indult Release | A tag olyan commiton volt, ahol még nem létezett a `release.yml` (a workflow fájlt a tag commitjából olvassa a GitHub) | Új tag a friss commiton |
| `postgres-0` `CrashLoopBackOff`, `No space left on device` | A gép lemeze betelt (a kind node ugyanazt a lemezt használja), nem a PVC volt kicsi | Hely felszabadítása (Docker prune, cache-ek), majd a pod újraindítása |
| `git push` rejected | A távoli `main`-en volt olyan commit, ami helyben nem | `git pull --rebase origin main`, majd push |
| `git pull --rebase` megtagadva | Nem commitolt módosítások | Commit vagy `git stash` |
| `ImagePullBackOff` (megelőzés) | A GHCR csomag alapból privát | Csomag publikussá tétele |

## 8. Korlátok és továbbfejlesztési lehetőségek

- A prod szinkron kézi lépés, nincs automatikus rollout.
- A prod PR-hoz nincs kötelező reviewer vagy branch protection.
- A titkok a `k8s-up.sh` scriptben jönnek létre, éles környezetben külső secret kezelő (pl. Sealed Secrets, External Secrets) javasolt.
- A bot a `main` ágra pusholja a tag frissítést, branch protection mellett ehhez külön engedély vagy PR-alapú folyamat kell.
- A `release.yml` a `ci.yml`-t a tag commitján meghívja (`needs: ci`). A `v0.1.7` Release futás (1 p 14 mp) rövidebb egy teljes CI-futásnál, ezért feltehetően még a kapu bevezetése előtti változattal készült; a kapu futási bizonyítéka új tag kiadásával készíthető.
- **Adatbázis-séma és visszaállítás.** A `git revert` csak az image-et állítja vissza. Jelenleg egyetlen (kezdeti) migráció van; a `downgrade` törli a táblákat, ezért éles adatnál nem használható, és séma-módosító kiadás visszavonása nincs kipróbálva. A visszavonhatóság feltétele a visszafelé kompatibilis migráció: először bővítés (új oszlop opcionálisan), a régi elem törlése csak egy későbbi kiadásban. A migráció az Argo CD `Sync` hookjaként fut a kiadás előtt (`migrate-job.yaml`).

## 9. Kipróbálás eredménye 

| Próba | Mi történt | Bizonyíték |
|---|---|---|
| Drift | az API-t kézzel 5 replikára skáláztuk, az Argo CD visszaállította 1-re | [gitops-drift.txt](../evidence/gitops-drift.txt) |
| Rollback | `git revert` után az image 0.1.7-ről 0.1.6-ra állt vissza | [gitops-07-rollback.txt](../evidence/gitops-07-rollback.txt) |
| Visszaállás | a revert visszavonása után ismét 0.1.7 fut | [gitops-07-rollback.txt](../evidence/gitops-07-rollback.txt) |