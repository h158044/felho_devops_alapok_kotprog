# Biztonság

## Védett eszközök
Adatbázis-jelszó, webhook URL (ha tokent tartalmaz), a GHCR-hozzáférés (a beépített `GITHUB_TOKEN`).

## Automatikus ellenőrzések

| Ellenőrzés | Hol fut | Mikor bukik | Bizonyíték |
|---|---|---|---|
| gitleaks (teljes git history) | `ci.yml`, `security` job (`fetch-depth: 0`) | bármely találatnál | az Actions futás naplója; helyi futás: `evidence/gitleaks.txt` |
| Trivy fájlrendszer-vizsgálat | `ci.yml`, `security` job | javítható HIGH vagy CRITICAL esetén (`ignore-unfixed`) | az Actions futás naplója |
| Trivy image-jelentés | `release.yml` | soha (csak jelentés: HIGH és CRITICAL) | `security-<verzió>` artifact (`trivy-report.txt`) |
| Trivy image-kapu | `release.yml`, a dev/staging tag átírása előtt | **csak javítható CRITICAL** esetén (`TRIVY_GATE_EXIT=1`) | az Actions futás naplója |
| SBOM (CycloneDX) | `release.yml` | nem kapu, csak előállítás | `security-<verzió>` artifact (`sbom.cdx.json`) |
| Repository-higiénia | `make check-repo` (CI `config` job) | hiányzó hivatkozott fájl, követett `.env`/kulcs, `:latest` címke | a CI-napló |

A gitleaks helyi futásának kimenete az `evidence/gitleaks.txt` fájlban van (v8.21.2, a teljes history: 36 commit, nincs találat, 2026-12-13). A CI-futás naplója is bizonyíték. Újrafuttatás és mentés:

```bash
docker run --rm -v "$PWD:/repo" ghcr.io/gitleaks/gitleaks:v8.21.2 git /repo --redact --verbose --no-color 2>&1 | tee evidence/gitleaks.txt
```

### Az image-vizsgálat eredménye és a kapu indoklása
A kapu szándékosan szűkebb, mint a jelentés: a fájlrendszer-vizsgálat HIGH és CRITICAL esetén is bukik, az image-kapu viszont
csak CRITICAL esetén. A HIGH találatok a jelentésben szerepelnek, de nem állítják meg a kiadást, mert többségük az alap
operációs rendszer csomagja, amelynek javítása a Debian frissítésétől függ, nem a Watchdog kódjától.

Az `evidence/02-trivy-scan.txt` a `watchdog:0.1.5` image vizsgálata (2026-12-11, Debian 13.8): 9 HIGH, 0 CRITICAL találat.
Az `evidence/trivy-0.1.7.txt` a jelenlegi, `0.1.7` image jelentése: ugyanaz a kép, ugyanaz a 9 HIGH és 0 CRITICAL találat
az `libc-bin` (glibc, CVE-2026-136270), az `libssl3t64`/`openssl`/`openssl-provider-legacy` (két OpenSSL CVE) és az `libzstd1`
csomagban; a 122 komponensből a Python-függőségekben nincs találat. Mindegyik találathoz van javított csomagverzió a Debianban.
A találatok **elfogadott kockázatnak** számítanak, amíg egy újraépített image jelentése nem mutatja a javított csomagokat:
az image-build a `python:3.12-slim` címkét használja, ezért egy újabb build várhatóan a frissített csomagokat húzza be, de ezt
nem ellenőriztem. Az SBOM (`evidence/sbom-0.1.7.cdx.json`, CycloneDX 1.6) a 0.1.7 image tartalmát rögzíti. Ha a kaput szigorítani
kell, a `release.yml` kapu-lépésében a `severity` értékét `CRITICAL,HIGH`-ra kell állítani, de ez a javítatlan base image mellett
leállítja a kiadást.

## Bemenetvalidáció és SSRF (ADR 0006)
A worker a felhasználó által megadott URL-t kéri le, ezért az API csak nyilvános http(s) címet fogad el (belső nevek, privát,
loopback, link-local és metadata-címek tiltva), az `interval_s` 10–86 400 s. A worker lekérés előtt feloldja a nevet és
tiltja a nem nyilvános címeket, átirányítást nem követ. Tesztek: `test_api.py`, `test_logic.py`, `test_probe.py`.
Maradék kockázat: DNS-rebinding a feloldás és a kapcsolódás között; a teljes védelemhez egress-szűrés kellene.

## Konténer-keményítés
Az image nem root felhasználóval fut (`uid 10001`). A Kubernetes podokon `readOnlyRootFilesystem`, `capabilities: drop ALL`,
`allowPrivilegeEscalation: false` és `seccomp: RuntimeDefault` van. Nincs `latest` címke (`make check-repo` ellenőrzi).

## Verziórögzítés (reprodukálhatóság)

| Elem | Rögzítés | Megjegyzés |
|---|---|---|
| API image base | `python:3.12-slim` | minor szintű címke, **digest nincs**: a build nem bitre azonos két időpontban |
| Postgres, Redis | `postgres:16.4`, `redis:7.4` | a Redis csak minor szintig rögzített, digest nincs |
| Prometheus, Grafana | `v3.0.1`, `11.3.0` | pontos verzió, digest nincs |
| Python-függőségek | `==` a `requirements*.txt`-ben | csak a közvetlen függőségek; tranzitív zárolás (lockfile) nincs |
| GitHub Actions | `@v4`, `@v3`, `@v0.36.0` stb. | verziócímke, nem commit-hash |
| Argo CD | `v2.13.2` (`scripts/k8s-up.sh`) | pontos verzió |

A digest-rögzítés nem készült el. Hatása: ugyanabból a commitból később épített image más patch-szintű alapcsomagokat
tartalmazhat. Ez a fenti HIGH találatok javulását is lehetővé teszi, de a pontos tartalmat a `security-<verzió>` SBOM rögzíti.

## Titkok
- **Repo:** nincs titok; az `.env` nincs verziókövetve, az `.env.example` csak helyi demóértéket tartalmaz (a compose a hiányzó `.env`-et hibával jelzi). A history tiszta (`evidence/gitleaks.txt`).
- **Compose:** az adatbázis-jelszó az `.env`-ből jön. A demóérték (`watchdog-dev-only`) és a Grafana alapjelszava (`admin-dev-only`, a compose-fájl alapértéke) csak helyi használatra való, a Prometheus és a Grafana portja `127.0.0.1`-re van kötve.
- **Kubernetes:** a jelszót a `scripts/k8s-up.sh` futásidőben generálja (`openssl rand -hex 16`), környezetenként külön `watchdog-secrets` Secretként él a klaszterben. A chart csak a Secret nevére hivatkozik (`secretName`), az értéke nincs a gitben. A Kubernetes Secret alapból csak base64-kódolt, titkosítás nyugalmi állapotban nincs konfigurálva.
- **CI:** külön titok nincs, a GHCR-be írás a beépített `GITHUB_TOKEN`-nel történik, a workflow-k `permissions` blokkja minimális.
- **Webhook URL:** a Helm-értékből (`webhookUrl`) kerül a podok környezeti változójába, nem Secretből. A demóban üres. Ha az URL tokent tartalmazna, az a gitbe kerülne az értékfájlban, ezért ilyenkor Secretbe kellene tenni (nincs megvalósítva).
- **Rotálás** (leírt eljárás, **nincs kipróbálva**): új jelszó generálása, Secret frissítése, `ALTER USER` a Postgresben, pod-újraindítás. Az ADR 0007 jelzi, hogy a klaszter újraépítésekor a Secret értéke megváltozik, ezért a már létező adatbázis-kötettel eltérés lehet.

## Repository-védelem (GitHub-beállítás, nem a repó része)
A branch protection nem a repó fájljaiból következik, ezért a repó nem igazolja. A javasolt beállítás a `main` ágon: pull request
kötelező, a `Watchdog CI` állapotok kötelezőek. A `release.yml` bot-commitban közvetlenül a `main`-re írja a dev/staging
tagjét, ezért ha a védelem ezt tiltja, a botnak kivétel kell. A prod pull requesthez jelenleg **nincs kötelező reviewer**
(lásd README, Ismert korlátok).

## Elfogadott kockázatok
| Kockázat | Indoklás |
|---|---|
| Nincs NetworkPolicy | a kind alapértelmezett CNI-ja nem érvényesíti |
| Redis nem tartós | ADR 0003 |
| Klaszteren belüli Postgres | tudatos egyszerűsítés (ADR 0002) |
| Javítható HIGH találatok a base image-ben | az image-kapu csak CRITICAL-ra áll le; lásd fent |
| Base image és Actions digest nélkül | lásd a Verziórögzítés táblát |
| Az image nincs aláírva (nincs cosign/attesztáció) | az SBOM és a Trivy-jelentés artifact, de a lánc nem aláírt |
| Nincs kötelező reviewer a prod PR-on | egy fős projekt |
| A webhook URL nem Secretből jön | a demóban üres, nem érzékeny; tokent tartalmazó URL-hez Secret kellene |
| A jelszórotáció nincs kipróbálva | a lépések leírtak (lásd Titkok), de a futtatás nem készült |
| Nincs titkosítás nyugalmi állapotban a Kubernetes Secretekhez | a kind alapbeállítása; éles klaszterben KMS/külső titokkezelő kell |
| A `v0.1.7` Release feltehetően a CI-kapu előtti workflow-val készült | a kapu futási bizonyítéka új tag kiadásával készíthető (`evidence/README.md`) |