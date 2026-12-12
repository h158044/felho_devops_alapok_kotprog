# Biztonság

## Védett eszközök
Adatbázis-jelszó, webhook URL.

## Automatikus ellenőrzések

| Ellenőrzés | Hol fut | Mikor bukik | Bizonyíték |
|---|---|---|---|
| gitleaks (teljes git history) | `ci.yml`, `security` job (`fetch-depth: 0`) | bármely találatnál | az Actions futás naplója; helyi futtatás: lásd lent |
| Trivy fájlrendszer-vizsgálat | `ci.yml`, `security` job | javítható HIGH vagy CRITICAL esetén (`ignore-unfixed`) | az Actions futás naplója |
| Trivy image-jelentés | `release.yml` | soha (csak jelentés: HIGH és CRITICAL) | `security-<verzió>` artifact (`trivy-report.txt`) |
| Trivy image-kapu | `release.yml`, a dev/staging tag átírása előtt | **csak javítható CRITICAL** esetén (`TRIVY_GATE_EXIT=1`) | az Actions futás naplója |
| SBOM (CycloneDX) | `release.yml` | nem kapu, csak előállítás | `security-<verzió>` artifact (`sbom.cdx.json`) |
| Repository-higiénia | `make check-repo` (CI `config` job) | hiányzó hivatkozott fájl, követett `.env`/kulcs, `:latest` címke | a CI-napló |

A gitleaks-kimenet nincs a repóban. A CI-futás naplója a bizonyíték; helyi mentése:

```bash
docker run --rm -v "$PWD:/repo" ghcr.io/gitleaks/gitleaks:v8.21.2 git /repo --redact --verbose 2>&1 | tee evidence/gitleaks.txt
```

### Az image-vizsgálat eredménye és a kapu indoklása
A kapu szándékosan szűkebb, mint a jelentés: a fájlrendszer-vizsgálat HIGH és CRITICAL esetén is bukik, az image-kapu viszont
csak CRITICAL esetén. A HIGH találatok a jelentésben szerepelnek, de nem állítják meg a kiadást, mert többségük az alap
operációs rendszer csomagja, amelynek javítása a Debian frissítésétől függ, nem a Watchdog kódjától.

Az `evidence/02-trivy-scan.txt` a `watchdog:0.1.5` image vizsgálata (2026-12-11, Debian 13.8): 9 HIGH, 0 CRITICAL találat,
az `libc-bin`/`libc6`, a `libssl3t64`/`openssl` és a `libzstd1` csomagban. Mindegyiknek van javított csomagverziója.
Ez a kimenet a 0.1.5-ös verzióra vonatkozik, a jelenlegi (0.1.7) image-re nincs a repóban vizsgálati kimenet; azt az adott
kiadás `security-<verzió>` artifactja tartalmazza. A találatok **elfogadott kockázatnak** számítanak, amíg egy újraépített
image jelentése nem mutatja a javított csomagokat. Ha a kapu szigorítandó, a `release.yml` kapu-lépésében a `severity`
értékét `CRITICAL,HIGH`-ra kell állítani, de ez a javítatlan base image mellett leállítja a kiadást.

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
A repóban nincs titok; `.env.example` csak helyi demóérték. Kubernetesben a jelszó futásidőben generálódik (scripts/k8s-up.sh), Secretként él a klaszterben.
Rotálás: új jelszó generálása, Secret frissítése, ALTER USER a Postgresben, pod-újraindítás.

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