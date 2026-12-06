# ADR 0002: Tartós adattár

Állapot: elfogadva

## Kontextus
Az ellenőrzési eredményeknek túl kell élniük az újraindítást. Kell egy olyan eszköz, amely egyedi megszorítással
biztosítja, hogy ugyanaz az ütemezett ellenőrzés ne kerüljön kétszer az adatok közé, és tranzakcióval együtt tudja
kezelni a target állapotát és az eredményt.

## Döntés
PostgreSQL 16. A `checks` táblán `UNIQUE(target_id, scheduled_for)`, az esedékes targetek kiválasztása
`FOR UPDATE SKIP LOCKED`-dal történik. Compose-ban önálló konténer és named volume, Kubernetesben StatefulSet.

## Alternatívák
- SQLite: egyszerű, de a több API-példány és a külön worker közös fájlhozzáférése gondot okozna, a Kubernetes-bemutatóban pedig
  nem skálázható több replikára.
- MongoDB: a séma szigorú és kicsi, a sémamentesség itt nem előny; az egyedi kulcsos idempotencia relációs modellben egyszerűbb.

## Következmények
Backup és restore kell (CronJob és `scripts/restore-drill.sh`). A klaszteren belüli Postgres nem éles szintű
(nincs replikáció és WAL-archiválás), ez tudatos egyszerűsítés a bemutatóhoz. Az adat Compose alatt a volume-ban marad;
a `make clean-data` szándékosan törli.