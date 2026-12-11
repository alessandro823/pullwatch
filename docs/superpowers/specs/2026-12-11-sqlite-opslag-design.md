# Ontwerp: de opslag naar SQLite

Alessandro: "ik vind het allemaal wat traag ... grootste probleem is de json opslag, die is
bij mij al 12 MB". Op 2026-12-05 viel SQLite af (route A in
`2026-12-05-main-thread-design.md`: JSON houden, werk van de main thread af). Die route is
gedaan; wat overblijft is het opslaan zelf, en dat schaalt met de grootte van de bestanden,
niet met de grootte van de wijziging.

## Metingen

Release-build, een kopie van een echte datamap (8.026 items in de geschiedenis, 11.783
pushes, 5.297 geziene sleutels, 3.891 checks; `seen.json` 7,5 MB, `branches.json` 6,3 MB,
`history.json` 5,1 MB, `versions.json` 2,7 MB).

| | JSON | SQLite |
|---|---|---|
| seen-state bewaren na een poll | 105 tot 142 ms | 7 tot 12 ms |
| geschiedenis bewaren na één klik | 115 tot 143 ms | 19 tot 24 ms |
| geschiedenis laden | 118 ms | 117 ms |
| seen-state laden | 120 tot 143 ms | 100 ms |
| eenmalige overname bij de eerste start | | 1,0 s |

`PollEngine` schreef `seen.json` na elke poll in zijn geheel, en `repoBranches` alleen al
is 5,6 MB. Bij Alessandro (12 MB `seen.json`, 27 MB `versions.json`) is het verschil
groter.

## Keuzes

- **SQLite van het systeem, via de C-API.** macOS heeft `libsqlite3` (3.54); een eigen
  laag van een paar honderd regels (`PullwatchStore/SQLite/`), geen afhankelijkheid, niets
  erbij in de acknowledgements. GRDB valt af (afhankelijkheid), SwiftData ook (`@Model`-klassen,
  standaard op de main thread, traag bij duizenden objecten).
- **Echte kolommen voor wat gezocht, gesorteerd of geprunet wordt, de hele rij als JSON
  ernaast.** Een nieuw veld blijft `decodeIfPresent` zonder schemastap; de `Codable`-typen
  van PullwatchCore blijven de waarheid. Een hele tabel laadt met één decodeerbeurt
  (`group_concat` van de JSON-kolom), anders kost een `JSONDecoder` per rij meer dan het
  lezen.
- **Alleen schrijven wat veranderde.** `TableMirror` onthoudt per tabel de rijen van de
  laatste lees- of schrijfbeurt en vergelijkt (`Equatable`); alleen een veranderde rij wordt
  gecodeerd, een rij die opschoof krijgt alleen een nieuwe `position`. De modellen houden hun
  waarde in het geheugen zoals nu; hun logica en tests veranderen niet.
- **Gewone rowid-tabellen.** `WITHOUT ROWID` liet bij rijen van honderden bytes de helft van
  de pagina's leeg (41 MB tegen 30 MB).
- **WAL, `synchronous = NORMAL`.** Bij stroomuitval gaat hoogstens de laatste transactie
  verloren; voorheen kon dat de laatste seconde zijn.
- **`config.json` blijft JSON.** Klein, met de hand te lezen, en `pullwatch-mcp` leest het.

## Overname en terugweg

- Bij de start neemt `LegacyImporter` elk JSON-bestand één keer over en verwijdert het,
  alleen als de database op schijf staat. Draait de app in het geheugen (schijf vol, geen
  rechten), dan leest hij de bestanden wel maar laat ze staan.
- Is een bestand nieuwer dan de laatste schrijfbeurt in de database (een oudere Pullwatch
  draaide even), dan wordt het opnieuw overgenomen en blijft het als `.bak` staan, voor
  het geval de datum loog (een teruggezette back-up).
- Alleen een bestand dat niet te decoderen is gaat opzij als `<naam>.corrupt-<tijd>-<id>`;
  een leesfout laat het staan voor de volgende start. Een beschadigde database gaat ook
  opzij; de app begint dan leeg en seedt stil, zoals bij een eerste start.
- Een rij die niet te decoderen is (een nieuwere versie schreef hem) wordt overgeslagen en
  blijft staan; alleen een rij met dezelfde sleutel vervangt hem.
- Een mislukte schrijfbeurt (database bezet, schijf vol) houdt de waarde vast en probeert
  het na vijf seconden opnieuw, tenzij er intussen iets nieuwers kwam.
- Een oudere versie na deze ziet de database niet: hij begint met een lege geschiedenis en
  seedt stil. Geen dubbele meldingen, wel een lege lijst tot de sync hem weer vult.

## Geheugen

Gemeten met `footprint` en `heap` op dezelfde kopie (Release-build, de database al gevuld).
De geïnstalleerde 0.12.1 stond op 504 MB met een piek van 557 MB; daarvan hield de tabel
van PR's 27 kopieën van de hele lijst vast (82 MB), via de rijen van SwiftUI.

| | voor | na |
|---|---|---|
| na het starten | 158 MB | 83 tot 87 MB |
| piek bij het laden | 142 MB | 108 MB |
| met de lijst van PR's open | 194 MB | 190 MB |

- Gelijke waarden delen (`Interner`, uit #33 samengevoegd met de tabel van deze PR): duizenden PR's en pushes hebben dezelfde avatar,
  repo en auteur. Een overload van `KeyedDecodingContainer.decode` voor `URL` en `String`
  in PullwatchCore deelt ze zolang er een tabel is (een `@TaskLocal`); het aantal `URL`'s
  ging van 58.567 naar 32.271, de strings van 23 naar 15 MB.
- Laden in stukken van 1.000 rijen: één groot `group_concat` zette de hele tabel als tekst in
  het geheugen naast wat eruit gedecodeerd werd.
- De tabel van PR's en tags krijgt een pagina van 200 rijen, en meer zodra het einde in
  beeld komt (`TablePage`). Zoeken, sorteren en "alles gelezen" gaan over alle rijen. Een
  kopie die SwiftUI vasthoudt is zo hooguit een pagina groot.
- Het versierapport per repo uit de database halen is niet gedaan: alle arrays ervan samen
  zijn 3,5 MB. De geschiedenis zelf is na het delen 5 MB, de spiegel ervan 9 MB.

## Niet in deze stap

De modellen vragen de database nog niet zelf (een lijst als query, zoeken met FTS5). Dat
kan per scherm, nu de data in tabellen staat.
