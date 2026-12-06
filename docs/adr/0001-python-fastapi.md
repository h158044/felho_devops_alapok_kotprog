# ADR 0001: Nyelv és keretrendszer

Állapot: elfogadva

## Kontextus
A rendszert egy ember fejleszti és üzemelteti. Olyan választás kell, amelyben gyorsan lehet iterálni, van érett
Prometheus-kliens, adatbázis-migrációs eszköz és tesztkörnyezet, és az API-t meg a workert nem kell kétszer megírni.

## Döntés
Python 3.12 és FastAPI az API-hoz, SQLAlchemy az adatbázis-modellekhez, Alembic a migrációkhoz. Az API és a worker
ugyanabból a csomagból és ugyanabból a Docker image-ből indul, csak a parancs más (`uvicorn` vagy `python -m watchdog.worker`).

## Alternatívák
- Go: kisebb image és gyorsabb futás, de egy főre a fejlesztési idő nagyobb költség, mint a futásidő; a terhelés
  (néhány ellenőrzés másodpercenként) nem indokolja.
- Node.js: hasonló fejlesztési sebesség, de a Prometheus-kliens és a migrációs eszközök itt jobban ismertek nekem.

## Következmények
Egy Dockerfile, egy függőséglista és egy CI-lánc. Az API és a worker közös adatbázis-modellt használ, így nincs
duplikált kód. Hátrány: a worker és az API együtt frissül, nem verziózható külön.