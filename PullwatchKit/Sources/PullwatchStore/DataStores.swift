public import Foundation
import PullwatchCore

nonisolated private let logger = Log(category: "store")

/// De stand van Pullwatch in één SQLite-database, `pullwatch.sqlite` in de datamap: de
/// geschiedenis, de branches, de stand van de poll-engine en de versiechecks. `config.json`
/// blijft een JSON-bestand (klein, met de hand te lezen, en ook door `pullwatch-mcp` gelezen).
public struct DataStores: Sendable {
    public static let fileName = "pullwatch.sqlite"

    public let database: Database
    public let history: HistoryStore
    public let branches: BranchLogStore
    public let seen: SeenStateStore
    public let versions: VersionReportStore
    public let versionHistory: VersionHistoryStore

    init(database: Database) {
        self.database = database
        history = HistoryStore(database: database)
        branches = BranchLogStore(database: database)
        seen = SeenStateStore(database: database)
        versions = VersionReportStore(database: database)
        versionHistory = VersionHistoryStore(database: database)
    }

    /// Opent de database in `directory` en neemt de JSON-bestanden van vóór de database over.
    /// Een beschadigd bestand gaat opzij en de app begint met een lege database; lukt ook dat
    /// niet (schijf vol, geen rechten), dan draait hij deze keer in het geheugen. De
    /// JSON-bestanden worden dan wel gelezen, maar blijven staan (`LegacyImporter`).
    public static func open(directory: URL) -> DataStores {
        let url = directory.appending(path: fileName)
        let stores = DataStores(database: openDatabase(at: url))
        LegacyImporter(directory: directory, database: stores.database).importAll(into: stores)
        return stores
    }

    /// Een lege database in het geheugen, voor de tests.
    public static func inMemory() throws -> DataStores {
        DataStores(database: try Database.inMemory())
    }

    private static func openDatabase(at url: URL) -> Database {
        do {
            return try Database(url: url)
        } catch let error as SQLiteError where error.isCorruption {
            logger.error("database beschadigd, opnieuw begonnen: \(error.description)")
            moveAside(url)
            do {
                return try Database(url: url)
            } catch {
                logger.error("nieuwe database maken mislukt: \(error.localizedDescription)")
            }
        } catch {
            logger.error("database openen mislukt: \(error.localizedDescription)")
        }
        logger.critical("database in het geheugen: niets wordt deze keer bewaard")
        // Een database in het geheugen opent altijd, behalve zonder geheugen.
        return try! Database.inMemory()
    }

    /// Zet het bestand en zijn WAL-bestanden opzij als `<naam>.corrupt-<tijd>-<id>`.
    private static func moveAside(_ url: URL) {
        let suffix = LegacyImporter.corruptSuffix()
        for extra in ["", "-wal", "-shm"] {
            let file = URL(filePath: url.path(percentEncoded: false) + extra)
            guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else { continue }
            let target = URL(filePath: url.path(percentEncoded: false) + suffix + extra)
            do {
                try FileManager.default.moveItem(at: file, to: target)
                logger.notice("beschadigde database bewaard als \(target.lastPathComponent)")
            } catch {
                logger.error("opzij zetten van \(file.lastPathComponent) mislukt: \(error.localizedDescription)")
            }
        }
    }
}
