import Foundation
import PullwatchCore

nonisolated private let logger = Log(category: "store")

/// Het schema van de database, als genummerde stappen. `PRAGMA user_version` onthoudt de
/// laatste stap; een nieuwe versie van de app voegt een stap toe en past nooit een oude aan.
///
/// Elke tabel heeft echte kolommen voor wat gezocht, gesorteerd of geprunet wordt (sleutel,
/// account, repo, datum, gelezen) en één JSON-kolom met de hele waarde van de rij, zoals de
/// `Codable`-typen van PullwatchCore hem schrijven. Zo blijft een nieuw veld een kwestie van
/// `decodeIfPresent`, zonder schemastap; de kolommen zijn een afgeleide om met SQL te zoeken,
/// en een hele tabel laadt met één decodeerbeurt (`TableMirror`). Lijsten met een volgorde
/// hebben `position`. Gewone rowid-tabellen: de rijen zijn te groot voor `WITHOUT ROWID`, dat
/// de pagina's dan half leeg laat.
enum Schema {
    struct Migration {
        let version: Int
        let sql: String
    }

    static let migrations: [Migration] = [
        Migration(version: 1, sql: """
            -- De geschiedenis: gemelde en gesyncte pull requests en tags (History).
            CREATE TABLE history_item (
                id TEXT NOT NULL UNIQUE,
                position INTEGER NOT NULL,
                kind TEXT NOT NULL,
                account_id TEXT NOT NULL,
                repo TEXT NOT NULL,
                detected_at REAL NOT NULL,
                is_read INTEGER NOT NULL,
                item TEXT NOT NULL
            ) STRICT;
            CREATE INDEX history_item_position ON history_item(position);
            CREATE INDEX history_item_unread ON history_item(kind) WHERE is_read = 0;

            -- Pushes naar branches van gevolgde repo's (BranchLog).
            CREATE TABLE branch_push (
                id TEXT NOT NULL UNIQUE,
                position INTEGER NOT NULL,
                account_id TEXT NOT NULL,
                repo TEXT NOT NULL,
                branch TEXT NOT NULL,
                pushed_at REAL NOT NULL,
                push TEXT NOT NULL
            ) STRICT;
            CREATE INDEX branch_push_position ON branch_push(position);

            -- De stand van de poll-engine (SeenState), één tabel per soort.
            CREATE TABLE seen_key (
                key TEXT NOT NULL UNIQUE,
                seen_at REAL NOT NULL
            ) STRICT;
            CREATE TABLE account_filter (
                account TEXT NOT NULL UNIQUE,
                settings TEXT NOT NULL
            ) STRICT;
            CREATE TABLE sync_mark (
                account TEXT NOT NULL UNIQUE,
                mark TEXT NOT NULL
            ) STRICT;
            CREATE TABLE tag_repo (
                key TEXT NOT NULL UNIQUE,
                seeded_at REAL NOT NULL
            ) STRICT;
            CREATE TABLE tag_fingerprint (
                key TEXT NOT NULL UNIQUE,
                fingerprint TEXT NOT NULL
            ) STRICT;
            CREATE TABLE pr_co_authors (
                key TEXT NOT NULL UNIQUE,
                at REAL NOT NULL,
                mark TEXT NOT NULL
            ) STRICT;
            CREATE TABLE pr_checks (
                key TEXT NOT NULL UNIQUE,
                at REAL NOT NULL,
                mark TEXT NOT NULL
            ) STRICT;
            CREATE TABLE pr_reviews (
                key TEXT NOT NULL UNIQUE,
                at REAL NOT NULL,
                mark TEXT NOT NULL
            ) STRICT;
            CREATE TABLE pr_queue (
                key TEXT NOT NULL UNIQUE,
                kind TEXT NOT NULL,
                at REAL NOT NULL
            ) STRICT;
            CREATE TABLE branch_heads (
                key TEXT NOT NULL UNIQUE,
                seen_at REAL NOT NULL,
                heads TEXT NOT NULL
            ) STRICT;
            CREATE TABLE repo_branches (
                key TEXT NOT NULL UNIQUE,
                checked_at REAL NOT NULL,
                tree TEXT NOT NULL
            ) STRICT;

            -- Het versierapport (VersionReport): één rij per repo, de rest in één rij.
            CREATE TABLE version_repo (
                id TEXT NOT NULL UNIQUE,
                position INTEGER NOT NULL,
                account_id TEXT NOT NULL,
                repo TEXT NOT NULL,
                versions TEXT NOT NULL
            ) STRICT;
            CREATE TABLE version_report (
                id TEXT NOT NULL UNIQUE,
                checked_at REAL NOT NULL,
                format INTEGER NOT NULL,
                latest_packages TEXT NOT NULL,
                advisories TEXT NOT NULL,
                advisory_misses TEXT NOT NULL,
                package_metadata TEXT NOT NULL,
                published_packages TEXT NOT NULL
            ) STRICT;

            -- Momentopnames van elke volledige versiecheck (VersionHistory).
            CREATE TABLE version_snapshot (
                id TEXT NOT NULL UNIQUE,
                position INTEGER NOT NULL,
                checked_at REAL NOT NULL,
                snapshot TEXT NOT NULL
            ) STRICT;
            CREATE INDEX version_snapshot_position ON version_snapshot(position);

            -- Per opslag (`StoreName`) wanneer hij het laatst bewaard is: zonder rij is er nog
            -- nooit iets bewaard (`load()` geeft nil), en de import van een JSON-bestand van
            -- vóór de database vergelijkt er de datum van het bestand mee.
            CREATE TABLE saved_value (
                name TEXT NOT NULL UNIQUE,
                saved_at REAL NOT NULL
            ) STRICT;
            """),
    ]

    /// De versie die deze app schrijft.
    static var currentVersion: Int { migrations.last?.version ?? 0 }

    /// Voert de stappen uit die het bestand nog mist, elk in een eigen transactie.
    static func migrate(_ connection: Connection) throws {
        let version = try connection.userVersion
        if version > currentVersion {
            // Een nieuwere Pullwatch schreef het bestand. Stappen voegen alleen toe, dus de
            // tabellen van deze versie staan er; lezen wat er is.
            logger.notice("database heeft schema \(version), deze versie kent \(currentVersion)")
            return
        }
        for migration in migrations where migration.version > version {
            try connection.transaction {
                try connection.execute(migration.sql)
                try connection.setUserVersion(migration.version)
            }
        }
    }
}
