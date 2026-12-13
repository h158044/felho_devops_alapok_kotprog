# ADR 0003: Feladatsor

Állapot: elfogadva

## Kontextus
Az ütemezést (mikor esedékes egy ellenőrzés) el kell választani a végrehajtástól (lassú, hibázó HTTP-lekérés), és
úgy kell felépíteni, hogy később több worker is dolgozhasson ugyanazon.

## Döntés
Redis lista: a worker `LPUSH`-sal teszi be az esedékes ellenőrzést, `BRPOP`-pal veszi ki. A kézbesítés legalább egyszeri
(at-least-once). Az adatbázisban az egyedi kulcs miatt a második feldolgozás nem hoz létre duplikált sort (ADR 0005; a feldolgozás maga ilyenkor is lefut).

## Alternatívák
- Csak Postgres lekérdezésként (SKIP LOCKED sorból dolgozva): kevesebb komponens, de az ütemezés és a lassú lekérések
  ugyanazt a kapcsolatot és tranzakciót foglalnák, a sorhossz pedig nem mérhető egyszerűen (`queue_length` metrika).
- RabbitMQ: nyugtázás és újrakézbesítés beépítve, viszont újabb szolgáltatás üzemeltetése egy főnek aránytalan.
- Kafka: túlzás ekkora terheléshez.

## Következmények
A Redis nem tartós: kiesésekor vagy újraindításakor a sorban lévő ellenőrzések elveszhetnek. Ezt a worker backoffal
kezeli, a kimaradt ellenőrzést pedig az `overdue_targets` mutató és a freshness SLI jelzi (docs/slo.md).