# Biztonság

## Védett eszközök
Adatbázis-jelszó, webhook URL.

## Automatikus ellenőrzések
- gitleaks: CI + teljes history (docs/evidence/gitleaks.txt)
- Trivy: fájlrendszer és image, HIGH/CRITICAL esetén bukik (ignore-unfixed)
- SBOM: CycloneDX, CI artifact
- Branch protection: PR + kötelező státuszok

## Bemenetvalidáció és SSRF (ADR 0006)
A worker a felhasználó által megadott URL-t kéri le, ezért az API csak nyilvános http(s) címet fogad el (belső nevek, privát,
loopback, link-local és metadata-címek tiltva), az `interval_s` 10–86 400 s. A worker lekérés előtt feloldja a nevet és
tiltja a nem nyilvános címeket, átirányítást nem követ. Tesztek: `test_api.py`, `test_logic.py`, `test_probe.py`.
Maradék kockázat: DNS-rebinding a feloldás és a kapcsolódás között; a teljes védelemhez egress-szűrés kellene.

## Konténer-keményítés
Nem root felhasználó, readOnlyRootFilesystem, capabilities drop ALL, seccomp RuntimeDefault, nincs latest címke, pinelt base image.

## Titkok
A repóban nincs titok; `.env.example` csak helyi demóérték. Kubernetesben a jelszó futásidőben generálódik (scripts/k8s-up.sh), Secretként él a klaszterben.
Rotálás: új jelszó generálása, Secret frissítése, ALTER USER a Postgresben, pod-újraindítás.

## Elfogadott kockázatok
| Kockázat | Indoklás |
|---|---|
| Nincs NetworkPolicy | a kind alapértelmezett CNI-ja nem érvényesíti |
| Redis nem tartós | ADR 0003 |
| Klaszteren belüli Postgres | tudatos egyszerűsítés (ADR 0002) |