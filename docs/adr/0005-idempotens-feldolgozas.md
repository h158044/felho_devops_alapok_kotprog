# ADR 0005: Idempotens feldolgozás

Állapot: elfogadva

## Kontextus
A sor legalább egyszeri kézbesítést ad: egy üzenet kétszer is megérkezhet (összeomlás a sorba írás és az adatbázis-frissítés
között, újraindítás, párhuzamos worker). Egy ellenőrzés kétszeri rögzítése hamis eredményt és hamis értesítést adna.

## Döntés
A worker előbb a Redisbe ír, utána frissíti az adatbázist; a `checks` táblába `INSERT ... ON CONFLICT DO NOTHING`
kerül az `(target_id, scheduled_for)` kulcson. Ha a sor már létezik (`rowcount == 0`), a feldolgozás megáll: nincs új
eredmény, nincs állapotváltás, nincs értesítés.

## Alternatívák
- Pontosan egyszeri kézbesítés elosztott tranzakcióval (Postgres és Redis között): nem megoldható egyszerűen.
- Előbb az adatbázis, utána a sor: összeomláskor az ellenőrzés kimaradna, ami rosszabb, mint egy duplikátum.

## Következmények
Duplikátum esetén csak egy felesleges HTTP-lekérés történik. Az idempotenciát a `test_end_to_end_and_idempotency`
teszt bizonyítja (ugyanaz az üzenet kétszer, egyetlen check sor).