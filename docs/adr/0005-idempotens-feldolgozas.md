# ADR 0005: Idempotens feldolgozás

Állapot: elfogadva

## Kontextus
A sor legalább egyszeri kézbesítést ad: egy üzenet kétszer is megérkezhet (összeomlás a sorba írás és az adatbázis-frissítés
között, újraindítás, párhuzamos worker). Egy ellenőrzés kétszeri rögzítése hamis eredményt és hamis értesítést adna.

## Döntés
A worker előbb a Redisbe ír, utána frissíti az adatbázist; a `checks` táblába `INSERT ... ON CONFLICT DO NOTHING`
kerül az `(target_id, scheduled_for)` kulcson, így ugyanabból az ütemezett üzenetből legfeljebb egy `checks` sor jöhet létre.
A kód ezen felül egy `rowcount == 0` feltétellel meg akarja állítani a feldolgozást, ha a sor már létezett (nincs állapotváltás,
nincs értesítés). **Ez a feltétel jelenleg nem működik**, lásd a Következményeket.

## Alternatívák
- Pontosan egyszeri kézbesítés elosztott tranzakcióval (Postgres és Redis között): nem megoldható egyszerűen.
- Előbb az adatbázis, utána a sor: összeomláskor az ellenőrzés kimaradna, ami rosszabb, mint egy duplikátum.

## Következmények
Az adatok szintjén az idempotencia megvalósul: az `UNIQUE` kulcs és az `ON CONFLICT DO NOTHING` miatt a duplikált üzenet nem
hoz létre második `checks` sort. Ezt a `test_end_to_end_and_idempotency` teszt bizonyítja (ugyanaz az üzenet kétszer, egyetlen
check sor).

**Ismert eltérés a tervtől.** A `process` függvény `res.rowcount == 0` feltétele nem teljesül, mert a SQLAlchemy 2.0 és a psycopg 3
ennél az `INSERT ... ON CONFLICT DO NOTHING` utasításnál `-1`-et ad vissza (helyben ellenőriztem: mind az első, mind a második
beszúrásnál `-1`; a `RETURNING` viszont duplikátumnál üres eredményt ad). A lefedettségi jelentés is mutatja, hogy a feltétel `return`
ága soha nem fut le (`worker.py` 104. sor). Egy duplikált üzenet ezért: (1) újabb HTTP-lekérést indít, (2) újra növeli a
`checks_total` számlálót, (3) a friss lekérés eredményéből újraszámolja a célpont állapotát, és (4) naplósort ír. Értesítés csak
akkor megy ki, ha az állapot ténylegesen változik. Hamis adat nem keletkezik, a metrika és a terhelés viszont enyhén torzulhat.

**Javítási javaslat (nincs megvalósítva).** Az `INSERT` után `.returning(Check.id)` és `if res.first() is None: return` feltétel.
A teszt jelenleg csak a sorok számát ellenőrzi, ezért ezt az ágat nem fedi.