# Main thread vrij houden: implementatieplan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Geen hapering boven 50 ms op de main thread bij een klik of een tick zonder nieuws, en binnen een seconde reageren na het opstarten, met Alessandro's data.

**Architecture:** Regexes één keer bouwen; mutaties van `@Observable`-waarden op één lokale kopie; opslaan via een actor die na een korte rust compact wegschrijft; een klik rekent alleen de tellers. Elke taak eindigt met dezelfde meting op dezelfde kopie van de data.

**Tech Stack:** Swift 6.4, SwiftUI, Swift Testing, `PullwatchCore`.

**Spec:** `docs/superpowers/specs/2026-12-05-main-thread-design.md`

## Global Constraints

- Geen nieuw bestandsformaat en geen nieuwe afhankelijkheid; een oudere Pullwatch leest de bestanden nog.
- Geen verloren wijziging bij afsluiten; bij een crash hoogstens de laatste rustperiode.
- Geen ander gedrag: dezelfde meldingen, lijsten en volgorde. Bestaande tests blijven ongewijzigd groen.
- `.claude/rules/swift.md`: geen `DispatchQueue`, geen `@unchecked Sendable`, één eigenaar per taak, Nederlandse comments.
- Meten: Release-build met symbolen (`STRIP_INSTALLED_PRODUCT=NO`), `-PullwatchDataDirectory <kopie> -PullwatchEphemeralSecrets YES`, `sample` en Time Profiler.

## Review Focus

1. Afsluiten vlak na een klik: de gelezen-status staat na een herstart nog op gelezen.
2. Twee wijzigingen binnen de rustperiode: beide staan op schijf, in de goede volgorde.
3. Een `history.json` van vóór deze versie (opgemaakt) wordt gelezen; de nieuwe (compact) ook door de oude decoder.
4. Een tick met nieuws na een tick zonder: meldingen en geschiedenis zoals voorheen.
5. Een regex in een `static let` gedraagt zich gelijk aan de literal (de bestaande tests van bereiken en detectie).

Ruling bij het ontwerp, stap 6 (`seen.json` opruimen): `SeenState.prune(now:maxAge:)` ruimt `checks` en `coAuthors` al op met de bewaartermijn van de geschiedenis; Alessandro's data groeit omdat die termijn lang staat. Geen taak; kost bij ongelijk: één latere taak.

---

### Task 1: Regexes één keer bouwen

**Files:**
- Modify: elke file onder `PullwatchKit/Sources/PullwatchCore/` met een regex-literal of `Regex(…)` in een functie (`Versions/Updates/Ranges/*`, `Versions/Detection/*`, `Versions/Registries/*`, `Packages/ContainerTag.swift`, `AgentBrief/AgentBrief+Text.swift`).

- [ ] Elke literal wordt een `private static let` op het type (of een `nonisolated` file-level `let` als het type een extensie is), met een Nederlandse comment waarom (`// Eén keer gebouwd: een literal compileert bij elke aanroep.`). Is `Regex` niet `Sendable` voor een static, dan een eenvoudige tekstverwerking.
- [ ] `swift test --package-path PullwatchKit -Xswiftc -warnings-as-errors`: alles groen.
- [ ] Meten: opstarten en een tick; cijfers in de ledger.
- [ ] Commit `perf: build each regex once`.

### Task 2: Geschiedenis en branches op één kopie bijwerken

**Files:**
- Modify: `Pullwatch/Pullwatch/PullRequests/HistoryModel.swift` (`apply`, `markRead`, `markAllRead`, `setRead`, `prune`, `removeAccount`, `removeHiddenDrafts`)
- Modify: `Pullwatch/Pullwatch/Branches/BranchesModel.swift` (`apply`, `trees` alleen bij verandering)

- [ ] `apply`: `var updated = history`, alle stappen op `updated`, aan het eind één `history = updated` als er iets veranderde.
- [ ] `didChangeHistory` krijgt een soort mee (`.items` of `.readState`); bij `.readState` roept `AppModel` alleen `overview.recomputeSidebar()` aan (`RepoOverview.summaries` leest geen gelezen-status).
- [ ] `PollingModel.tick`: `branches.trees` alleen toewijzen als de engine iets nieuws heeft (de engine geeft een teller mee, of de toewijzing gebeurt alleen na een branch-poll die iets deed).
- [ ] App-tests (`-only-testing:PullwatchTests`) en package-tests groen; meten.
- [ ] Commit `perf: update history and branches on one copy`.

### Task 3: Opslaan buiten de main thread

**Files:**
- Create: `PullwatchKit/Sources/PullwatchCore/Support/DeferredFileStore.swift`
- Modify: `JSONFileStore.swift` (optie `compact`), `AppServices.swift`, `HistoryModel.swift`, `BranchesModel.swift`, `VersionsModel.swift`, `AppDelegate.swift`, `PollEngine`-store van `seen.json` (compact)
- Test: `PullwatchKit/Tests/PullwatchCoreTests/Support/DeferredFileStoreTests.swift`

**Interfaces:**
- Produces: `public actor DeferredFileStore<Value: Codable & Sendable>`, `init(store: JSONFileStore<Value>, delay: Duration = .seconds(1), clock: any Clock<Duration> = ContinuousClock())`, `func schedule(_ value: Value)`, `func flush() async`, `nonisolated func load() throws -> Value?`.

- [ ] Tests: ``@Test func `Two values within the delay write once, the last one`()``; ``@Test func `Flush writes at once`()``; ``@Test func `Compact output decodes with the old store`()``; met een tijdelijke map en `TestClock`.
- [ ] Implementatie: bewaart de laatste waarde, één eigen schrijftaak die na `delay` codeert en schrijft; `flush` annuleert de wachttijd en schrijft nu.
- [ ] `AppDelegate.applicationShouldTerminate` geeft `.terminateLater`, wacht op `flush()` van alle opslagen en antwoordt dan.
- [ ] Gates; meten met een klik (gelezen) en een tick.
- [ ] Commit `perf: save off the main thread, compact and coalesced`.

### Task 4: Wat nog boven 50 ms zit

- [ ] Opnieuw meten: opstarten, tick, klik, wisselen van onderdelen (Time Profiler met kliks van Alessandro, of de snapshot-tour).
- [ ] Wat nog boven 50 ms zit (verwacht: `packageSummaries()` bij opstarten, `recomputeRepoSummaries`) gaat `@concurrent`, zoals `RepoCheckTables.build`.
- [ ] Gates; commit `perf: …` per onderdeel.

### Task 5: Afronden

- [ ] Changelog-fragment `changelog.d/<PR>-main-thread.changed.md`.
- [ ] Meetcijfers voor en na in de PR-beschrijving.
