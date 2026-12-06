# Reviews: meldingen bij comments, approvals en een PR die klaar is

Datum: 2026-11-30

## Waarom

In sommige repo's eist een policy twee reviewers voordat een PR kan
completen. Nu moet Alessandro steeds zelf gaan kijken of de approvals er al
zijn. Hij wil een melding bij zijn eigen open PR's als:

1. iemand er een comment op zet;
2. iemand hem goedkeurt (approve);
3. iemand wijzigingen vraagt (afkeurt);
4. hij gereed is: de Complete- of Merge-knop werkt nu.

Het laatste punt is het belangrijkste.

## Doelen

- Vier nieuwe meldingen, alleen voor je **eigen open** PR's:
  - **Nieuwe comments**: comments van anderen. Een antwoord in een draad
    telt ook. Eigen comments en die van bots tellen niet.
  - **Goedgekeurd**: een reviewer keurde de PR goed.
  - **Wijzigingen gevraagd**: een reviewer keurde de PR af (Azure DevOps:
    stem -10 of -5; GitHub: "Request changes"). Gekozen door Alessandro na
    de bouwerscheck.
  - **Gereed**: alles is groen en de PR kan nu completen of mergen.
- "Gereed" betekent dat **alles** groen is (keuze B van Alessandro): de
  vereiste reviewers, de builds, de andere blokkerende policy's en geen
  merge-conflict. Pullwatch leest dat af bij de dienst en telt zelf niets na.
- **Per repo aan te zetten, standaard uit.** In de repo-instellingen
  (`WatchSet`) komt een keuze "Reviews op mijn PR's" naast "Gemerged".
  Zonder dat vinkje doet Pullwatch voor die repo niets extra's: geen
  verzoeken en geen meldingen.
- Onder Instellingen > Meldingen komt per soort een eigen schakelaar (net
  als bij de andere soorten). Die staan standaard **aan**, want het vinkje
  per repo is de echte keuze.
- Eerst **Azure DevOps en GitHub**.

## Geen doelen

- Geen meldingen over PR's van anderen, ook niet als jij er reviewer op
  bent (kan later een eigen soort worden).
- Pullwatch toont de comments zelf niet. Een klik op de melding opent de PR
  in de browser.
- Geen nieuwe kolom of badge in de PR-lijst in deze versie.
- Geen MCP-velden of -tools voor reviews in deze versie.
- GitLab (`detailed_merge_status`), Bitbucket en Gitea nog niet; daar komt
  per dienst een eigen issue voor.
- Geen acties: Pullwatch keurt niets goed en completet niets.

## Anti-doelen (dan is het mislukt, ook als het werkt)

- Een stortvloed meldingen bij het aanzetten. De eerste keer dat de reviews
  van een PR opgehaald worden blijft stil, net als bij de checks: alleen een
  verandering daarna meldt.
- Een melding voor je eigen comment of je eigen stem.
- Dezelfde melding nog eens na een herstart (de vorige stand staat in
  `seen.json`).
- "Gereed" terwijl de knop nog grijs is, bijvoorbeeld door een build die nog
  loopt of een merge-conflict.
- Merkbaar meer verkeer voor wie de functie niet aanzet.

## Aanpakken

1. **Meeliften op de checks (gekozen).** De reviews gaan mee in de
   bestaande ophaalronde per PR (`PRProvider.details`). Azure DevOps heeft
   de reviewers al in de PR-lijst en de policy-evaluaties al voor de checks;
   GitHub zet de velden in dezelfde GraphQL-vraag. Weinig extra verkeer, en
   het volgt het ritme van de poll.
2. **Een eigen ophaalronde voor reviews** met een eigen interval. Schoner
   gescheiden, maar bij Azure DevOps dubbele policy-verzoeken. Afgevallen.
3. **De meldingsdiensten van de diensten zelf** (GitHub Notifications).
   Azure DevOps heeft geen API daarvoor. Afgevallen.

Alessandro koos aanpak 1, eerst voor Azure DevOps en GitHub.

## Werking

### Wat er per PR bekend is

Een nieuw type in `PullwatchCore/Model/`, `PRReviews`:

- `approvedBy: [String]`: de namen van wie nu goedkeurt (Azure DevOps:
  stem 10 of 5; GitHub: de laatste review per persoon is `APPROVED`).
- `changesRequestedBy: [String]`: wie nu wijzigingen vraagt (Azure
  DevOps: stem -10 of -5; GitHub: de laatste review per persoon is
  `CHANGES_REQUESTED`).
- `comments: [ReviewComment]`: de comments van anderen, elk met een vast id
  (Azure DevOps: `<threadId>/<commentId>`; GitHub: het `databaseId`), de
  auteur en de datum. Hooguit de laatste 50; ouder telt niet.
- `isReady: Bool?`: of de PR nu kan completen of mergen; nil als de dienst
  het niet zegt.
- Een geval `needsPermission`, zoals bij `PRChecks`: de dienst weigert het,
  geen melding, wel een regel in het log.

`PullRequest` krijgt `reviews: PRReviews?` (optioneel in de JSON, zoals
`checks`). `PRDetails` krijgt `reviews: [String: PRReviews]`, en
`PRProvider.details` een parameter `reviewsOf: Set<String>`; de standaard
geeft niets terug.

### Wanneer ze opgehaald worden

- Alleen voor open PR's van jezelf (`PollEngine.isOwn`) in een repo met het
  vinkje "Reviews op mijn PR's" aan, en geen draft.
- Bij elke poll, hooguit 50 per account (zoals `checkLimit`). Een eigen open
  PR heeft weinig verzoeken nodig en het zijn er meestal maar een paar.
- Het vinkje staat in `WatchSet`. De engine leest het via
  `Account.watch(for:)`.

### De vorige stand

`SeenState` krijgt `reviews: [String: ReviewMark]` per dedupKey: de ids van
de comments die al gezien zijn, wie goedkeurde, `isReady`, en het moment.
Het wordt net als `checks` na 30 dagen opgeruimd. Een PR zonder
`ReviewMark` krijgt er stil een.

### Wanneer er een melding komt

Na het ophalen vergelijkt `PollEngine` de nieuwe stand met de `ReviewMark`:

- **Nieuwe comments**: ids die er nog niet waren, van iemand anders dan
  jijzelf en geen bot. Eén melding per PR per poll, met het aantal en de
  namen ("2 nieuwe comments van Jan en Piet"). Id `<dedupKey>:comments`, dus
  een volgende vervangt de vorige.
- **Goedgekeurd**: een naam in `approvedBy` die er de vorige keer niet in
  stond. Id `<dedupKey>:approved`. Als dezelfde poll ook "gereed" geeft,
  vervalt deze melding: "gereed" zegt meer.
- **Wijzigingen gevraagd**: een naam in `changesRequestedBy` die er de
  vorige keer niet in stond. Id `<dedupKey>:changes`. De samenvatting van
  die review telt niet ook nog als nieuwe comment in dezelfde poll.
- **Gereed**: `isReady` gaat van `false` naar `true`. Id
  `<dedupKey>:ready`. Gaat de PR daarna weer naar niet-gereed (een nieuwe
  push, een build die faalt) en later weer naar gereed, dan komt er een
  nieuwe melding.
- Een onbekende stand (nil: GitHub `UNKNOWN` terwijl het nog rekent, Azure
  DevOps `mergeStatus` `queued`) verandert de opgeslagen `isReady` niet
  (keuze van Claude). Zo geeft gereed, onbekend, gereed geen tweede
  melding.

Het resultaat gaat via `PollResult` (vier lijsten, zoals `failedChecks`)
naar `NotificationPlanner` als vier nieuwe `RepositoryItem`-gevallen.
`watchKind` is `.pullRequests`.

### Meldingssoorten en belang

Vier nieuwe gevallen in `NotificationKind`: `reviewComment`, `approved`,
`changesRequested` en `readyToComplete`. Elk heeft een schakelaar in `NotificationSettings`,
standaard aan (anders dan `checksFailed`, dat standaard uit staat: hier is
het vinkje per repo de keuze), in `switchable` direct na `checksFailed`. Het belang
(`NotificationImportance`):

- `readyToComplete`: actief met geluid, relevantie 0.64 (daar wacht je op);
- `changesRequested`: actief met geluid, 0.63;
- `approved`: actief, 0.58;
- `reviewComment`: actief, 0.57.

Elke soort krijgt een eigen glyph in `NotificationGlyph` en voorbeelden in
`NotificationSamples`.

### Azure DevOps

- **Reviewers**: `PullRequestDTO` krijgt `reviewers` (`displayName`, `id`,
  `vote`, `isRequired`). Die staan al in het antwoord van de PR-lijst, dus
  er komt geen verzoek bij. Stem 10 en 5 tellen als goedgekeurd.
- **Gereed**: de policy-evaluaties (`_apis/policy/evaluations`, hetzelfde
  verzoek als in `checks(of:)`), nu voor alle policy's met
  `isBlocking == true` en `isEnabled != false`. Gereed als ze allemaal
  `approved` of `notApplicable` zijn, `mergeStatus` gelijk aan `succeeded` is
  en de PR geen draft is. `PullRequestDTO` krijgt daarvoor `reviewers` en
  `mergeStatus`; ze staan al in het antwoord, maar het DTO leest ze nog niet.
- De checks worden niet bij elke poll opgehaald (alleen bij een nieuwe
  revisie, lopende of mislukte checks), en approvals veranderen de revisie
  niet. De reviews halen hun evaluaties daarom zelf op, bij elke poll. Vraagt
  dezelfde poll ook de checks van die PR, dan wordt het antwoord gedeeld.
  Kosten: hooguit twee verzoeken per eigen open PR per poll, alleen in repo's
  met het vinkje aan (keuze van Claude: het zijn er meestal een paar).
- Mag het token de evaluaties niet lezen (401/403), dan is `isReady` nil.
- **Comments**: één verzoek per PR,
  `pullRequests/{id}/threads`. Alleen comments met `commentType == "text"`,
  niet `isDeleted`, en niet van jezelf (`author.id` tegen
  `currentUserId()`). Systeemdraden (stemmen, pushes) hebben een ander
  `commentType` en vallen weg.
- Bots (keuze van Claude): Azure DevOps heeft geen bot-vlag. Een comment
  telt niet als de auteur een dienstidentiteit is: `uniqueName` zonder "@",
  of een naam die eindigt op "Build Service" (zoals "Project Collection
  Build Service"). Tools als SonarCloud die onder een gewoon account posten
  tellen dus wel mee.
- Een 401 of 403 geeft `needsPermission`. Het token heeft "Code (read)"
  nodig, en dat heeft het al.

### GitHub

In dezelfde GraphQL-vraag als de checks (`GitHubProvider+Details`), per PR:

- `reviewDecision` en `latestOpinionatedReviews(first: 20) { author { login } state }`;
- `mergeStateStatus`: gereed bij `CLEAN` of `HAS_HOOKS`. Niet bij
  `UNSTABLE`, want dan faalt er een check, en dat is niet "alles groen";
- `comments(last: 50)` (gesprek) en `reviewThreads(last: 50) { comments(last: 20) }`
  (comments in de code), elk met `databaseId`, `author { login }` en
  `createdAt`. Een `author` die een `Bot` is valt weg.
- `reviews(last: 20) { databaseId author { login } state body createdAt }`:
  de samenvatting (`body`) van een review van iemand anders telt als comment
  als hij niet leeg is. Zo meldt ook een "Request changes" met alleen een
  samenvatting.
- De GitHub App heeft "Pull requests: read" al nodig voor de PR's; er komt
  geen recht bij. Kan `mergeStateStatus` niet gelezen worden, dan is
  `isReady` nil en komt er geen gereed-melding. Comments en approvals werken
  dan wel.

### Bronnen

De reviews volgen het vinkje per repo en niet de bron CI-checks
(`DataSourceID.ciChecks`): wie de checks uit zet, krijgt nog steeds
"Gereed" (keuze van Claude). Het tabblad Bronnen (`SourcesOverview`) noemt
de nieuwe verbindingen (de draden en evaluaties bij Azure DevOps).

### Instellingen en tekst

- Per repo (`RepoFollowList`): een vinkje "Reviews op mijn PR's". Aanzetten
  zet ook het volgen van PR's aan; PR's uit zet het uit (zoals Gemerged).
- Instellingen > Meldingen: vier schakelaars onder "Mislukte checks van je
  eigen pull requests".
- Alle tekst in nl, en, de en fr. De website (`site/`, de pagina over
  meldingen en die over repo's volgen, in alle vier de talen) en een
  changelog-fragment gaan mee.

## In pull requests

1. **Core en Azure DevOps**: het model, de engine, de meldingen, de
   instellingen en de Azure DevOps-provider, met tests en de website.
2. **GitHub**: de GraphQL-velden en hun tests.

Elk krijgt een issue in de tracker, onder één epic.

## Testen

- `PollEngine`: met een nep-provider de overgangen (eerste keer stil, een
  nieuwe comment, eigen comment stil, bot stil, nieuwe approval, wijzigingen
  gevraagd zonder dubbele comment-melding, gereed,
  weer niet gereed en weer gereed, approval en gereed in één poll geeft
  alleen gereed, repo zonder vinkje vraagt niets op).
- Azure DevOps: fixtures van `threads`, de policy-evaluaties en de PR-lijst
  met reviewers, in `PullwatchAzureDevOpsTests`.
- GitHub: een GraphQL-antwoord als fixture in `PullwatchGitHubTests`.
- `WatchSet` en `NotificationSettings`: oude JSON zonder de nieuwe velden
  geeft de standaard.
- Het scherm: de repo-instellingen en Meldingen in licht en donker, Nederlands
  en Engels, op de kleinste venstergrootte.

## Aan de bouwer

- Hoe `PRReviews` precies in Swift vorm krijgt (struct met een
  `needsPermission`-geval of een enum zoals `PRChecks`).
- De precieze Nederlandse meldingsteksten, binnen de regels van CLAUDE.md.
- Of de 50 comments per PR genoeg zijn, of dat er gepagineerd moet worden.
