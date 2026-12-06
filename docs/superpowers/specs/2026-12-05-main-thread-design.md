# Ontwerp: de main thread vrij houden

Alessandro: "kan je de hele applicatie sneller maken? hij voelt best traag aan", vooral
"bij het klikken, ook bij het wisselen van onderdelen". Gekozen route: de opslag blijft
JSON, maar het werk gaat van de main thread af en er wordt minder gedaan (route A; SQLite
en SwiftData vielen af: grote ombouw en migratie, terwijl het meeste werk niet in het
lezen of schrijven van bestanden zit).

## Metingen

Release-build met symbolen, op een kopie van Alessandro's datamap (12.371 items in de
geschiedenis, 269 repo's, 880 packages met metadata; `history.json` 12 MB, `seen.json`
12 MB, `versions.json` 27 MB, `branches.json` 6 MB), Time Profiler en `sample`.

1. **Opstarten: 12 s main thread vast.** 8 s daarvan is `Regex.init(_regexString:)`:
   een regex-literal wordt bij elke aanroep opnieuw gecompileerd, en
   `VersionsModel.init` → `recomputeVisibleReport` → `packageSummaries()` →
   `UpdateContext.newestUsable` → `NpmRange.parse` en de andere bereiken doen dat per
   package per versie. 0,6 s is `JSONDecoder`.
2. **Elke 15 s een hapering.** De loop in `AppModel` roept `PollingModel.tick()` aan,
   ook als er geen poll nodig is. `HistoryModel.apply` loopt dan in negen stappen
   (merge, update, prune, drafts) langs alle items: ongeveer 200 ms zonder nieuws. Met
   nieuws komen er het opslaan en `overview.recomputeRepoSummaries()` bij. In de app
   van Alessandro zelf: om de 16 s 300 ms.
3. **Een klik op een PR.** `markRead` schrijft de hele geschiedenis opnieuw weg (JSON,
   opgemaakt en gesorteerd, op de main thread; alleen al het coderen kost 110 tot
   400 ms), en `didChangeHistory` rekent alle repo-samenvattingen en de zijbalk opnieuw
   uit.
4. **`seen.json` groeit.** `checks` (5.669) en `coAuthors` (7.412) worden nooit
   opgeruimd.

## Doelen

- Geen hapering van meer dan 50 ms op de main thread bij een klik of bij een tick
  zonder nieuws, met Alessandro's data.
- Opstarten: het menu-bar-icoon en het venster reageren binnen een seconde.
- Daarna opnieuw meten bij het wisselen van onderdelen; wat dan nog traag is, krijgt
  een eigen taak of pull request.

## Niet-doelen en anti-doelen

- Geen andere opslag, geen nieuw bestandsformaat, geen nieuwe afhankelijkheid.
  Een oudere versie leest de bestanden nog (compacte JSON is dezelfde JSON).
- Geen verloren wijziging: wat in het geheugen staat, staat bij afsluiten op schijf.
  Bij een crash mag hoogstens de laatste seconde weg zijn.
- Geen ander gedrag: dezelfde meldingen, dezelfde lijsten, dezelfde volgorde.

## Wat er verandert

1. **Regexes één keer bouwen.** Elke regex-literal in `PullwatchCore` die in een functie
   staat, wordt een `static let` (of eenvoudige tekstverwerking waar dat korter is). Het
   meeste staat in `Versions/` (bereiken, detectie, registries).
2. **Opslaan buiten de main thread.** Een opslag per bestand die een waarde aanneemt en
   die na een korte rust (rond 1 s) compact wegschrijft op een eigen actor; meerdere
   wijzigingen kort na elkaar worden één schrijfbeurt. Bij afsluiten
   (`applicationWillTerminate`) wordt alles nog weggeschreven. Geldt voor
   geschiedenis, branches en het versierapport; `PollEngine` schrijft `seen.json` al
   buiten de main thread, die gaat alleen compact.
3. **`HistoryModel.apply` zonder nieuws doet niets.** Elke stap stopt meteen bij een
   lege invoer; wat wel iets te doen heeft, zoekt via een index op id in plaats van
   langs alle items.
4. **Een klik rekent alleen de tellers.** Gelezen of ongelezen verandert alleen de
   zijbalk-tellers, niet de repo-samenvattingen.
5. **Zwaar rekenwerk van de main thread af.** `packageSummaries()` en de
   repo-samenvattingen worden `@concurrent` uitgerekend, zoals `RepoCheckTables.build`
   al doet, als ze na stap 1 nog boven de 50 ms uitkomen.
6. **`seen.json` opruimen.** De `checks` en `coAuthors` van PR's die niet meer open in
   een poll staan, gaan weg zodra de PR gesloten is (de stand van open PR's blijft, dus
   geen dubbele meldingen).
7. **Branches.** `branches.trees` wordt alleen bijgewerkt als de boom veranderde.

## Aanpakken

- **A, gekozen:** JSON houden, werk van de main thread af en minder doen.
- B: SQLite (GRDB), een klik is één `UPDATE`. Grote ombouw, migratie en een nieuwe
  afhankelijkheid; pas zinvol richting honderdduizend items.
- C: SwiftData. Standaard op de main thread, bekend traag bij duizenden objecten,
  dezelfde migratie als B.

## Aan de bouwer

De volgorde van de stappen, de precieze rustperiode van het opslaan, en of stap 5 nodig
is, volgen uit de metingen tussendoor. Elke stap wordt opnieuw gemeten met dezelfde
kopie van de data, en de cijfers komen in de pull request.
