# ADR 0006: Bemenetvalidáció és SSRF-védelem

Állapot: elfogadva

## Kontextus
A worker a felhasználó által megadott URL-t kéri le a szerver hálózatából. Ha ez bármilyen címet elfogad, a felhasználó
belső szolgáltatásokat érhet el (adatbázis, Redis, Kubernetes-API, felhős metadata-végpont), és a válaszkódból
információt szerezhet. A túl gyakori intervallum pedig a worker és a célpont terhelését növelné.

## Döntés
- `interval_s`: 10–86 400 másodperc, az API 422-vel elutasítja a tartományon kívülit.
- Az API csak a nyilvános `http(s)` címeket fogadja el (IP-literál, belső nevek és egycímkés nevek tiltva).
- A worker lekérés előtt feloldja a nevet, és nem kapcsolódik, ha bármely cím nem nyilvános; átirányítást nem követ.

## Alternatívák
- Csak az API-ban ellenőrizni: a DNS később mutathat belső címre, ezért a worker oldali ellenőrzés is kell.
- Engedélyezőlista (csak előre jóváhagyott tartományok): biztonságosabb, de a felhasználó szabadon vehetne fel célpontot,
  ez a termék lényege.
- Egress-szűrés hálózati szinten (NetworkPolicy, proxy): a legerősebb, de a kind alapértelmezett CNI-ja nem érvényesíti.

## Következmények
Ismert maradék kockázat a DNS-rebinding a feloldás és a kapcsolódás között; ezt a hálózati szűrés zárná be (docs/security.md).
A 3xx válasz elérhetőnek számít, mert az átirányítást nem követjük.