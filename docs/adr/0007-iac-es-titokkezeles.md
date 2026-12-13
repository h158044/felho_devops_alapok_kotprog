# ADR 0007: Infrastruktúra kódként és titokkezelés

Állapot: elfogadva

## Kontextus
Az értékelés az infrastruktúra és a konfiguráció reprodukálhatóságát várja. Egy főre méretezett rendszerről van szó,
amely egy gépen (Docker Compose) és egy helyi kind klaszteren fut; felhőszolgáltatói erőforrás (VM, hálózat, adatbázis-szolgáltatás)
nincs. A titkok (adatbázis-jelszó, webhook URL) nem kerülhetnek a gitbe.

## Döntés
**Mindent, ami futtatható és konfigurálható, deklaratív fájl írja le a gitben:**

| Réteg | Leírás | Hol |
|---|---|---|
| Helyi környezet | Compose fájlok, `.env.example` minta | `docker-compose*.yml` |
| Alkalmazás Kubernetesen | Helm chart + környezetenkénti értékek | `deploy/chart/` |
| Kívánt állapot, kiadás | Argo CD Application objektumok, automatikus szinkron dev/staging, kézi prod | `deploy/argocd/` |
| Megfigyelhetőség | Prometheus konfiguráció, szabályok, Grafana provisioning és dashboard | `observability/` |
| Build, vizsgálat, kiadás | GitHub Actions munkafolyamatok | `.github/workflows/` |
| Adatbázis séma | Alembic migrációk | `services/api/migrations/` |

**Nem használok Terraformot vagy Ansible-t.** Nincs olyan felhős vagy gépi erőforrás, amelyet ezek kezelnének: a klasztert a
`kind` adja egy fejlesztői gépen, az Argo CD-t pedig a `scripts/k8s-up.sh` telepíti rögzített verzióval (`v2.13.2`). Az egyetlen
imperatív lépések a klaszter létrehozása (`kind create cluster`) és a Secretek létrehozása; ezek a `k8s-up.sh`-ban vannak,
ismételhetők (a script idempotens: létező klasztert és Secretet nem ír felül).

**Titkok:**
- A `.env` nincs verziókövetve; a mintában (`.env.example`) csak helyi demóérték van.
- Kubernetesben a jelszót a `k8s-up.sh` futásidőben generálja (`openssl rand`), `watchdog-secrets` Secretként él a
  klaszterben, a chart csak a nevére hivatkozik (`secretName`).
- A CI-ben a registry-hozzáférés a beépített `GITHUB_TOKEN`, külön titok nincs.
- A webhook URL jelenleg Helm-értékként (`webhookUrl`) jut a podokba, nem Secretből. A demóban üres; tokent tartalmazó URL-nél ez a titok gitbe kerülését jelentené, ezért az éles használathoz Secretre kellene cserélni. Ez ismert, el nem készült javítás.
- Ellenőrzés: gitleaks a teljes historyn (CI), `make check-repo`.

## Alternatívák
- **Terraform a klaszterhez:** a kind-nek van deklaratív konfigurációs fájlja, de ehhez a rendszerhez egy parancs elég; a Terraform
  állapotfájl és a provider felesleges összetettséget adna egyetlen helyi klaszterhez. Valódi felhős környezetnél (EKS/AKS/GKE) ez lenne a következő lépés.
- **Sealed Secrets / External Secrets / SOPS:** a titkot verziózhatóvá tennék, és a Secret is deklaratív lenne. Egy egygépes
  bemutatóhoz a futásidejű generálás egyszerűbb és nem tárol titkot a repóban; éles környezetben külső titokkezelő kell.
- **Titok a Helm értékfájlban:** elvetve, mert a gitbe kerülne.

## Következmények
- Egy tiszta gépen `make k8s-up` után a klaszter a gitből felépíti magát; a Secret értéke viszont minden klaszterben más
  (újraépítésnél az adatbázis-jelszó új, a PVC-ben lévő régi adatbázisnál ez eltérést okozhat, ezért az adatot a mentés hordozza,
  nem a klaszter).
- A kind klaszter konfigurációja nincs fájlban rögzítve (alapbeállítások). Ha portok vagy csomópontok számát kell rögzíteni, `kind` konfigurációs fájlt kell felvenni.
- A titkok rotálása kézi és nincs kipróbálva (`docs/security.md`). A Kubernetes Secret nyugalmi állapotban nincs külön titkosítva.