import Foundation
import PullwatchCore

nonisolated private let logger = Log(category: "store")

/// Neemt de JSON-bestanden van vóór de database één keer over (`history.json`, `branches.json`,
/// `seen.json`, `versions.json`, `version-history.json`).
///
/// Een bestand verdwijnt alleen als de database op schijf staat: met een database in het
/// geheugen (de schijf vol, geen rechten) leest de app het wel, maar laat het staan, zodat het
/// er bij de volgende start nog is. Een bestand dat nieuwer is dan de laatste schrijfbeurt in
/// de database (een oudere Pullwatch draaide even) wordt opnieuw overgenomen; het blijft dan
/// als `<naam>.json.bak` staan, voor het geval de datum loog (een teruggezette back-up). Alleen
/// een bestand dat niet te decoderen is gaat opzij als `<naam>.corrupt-<tijd>-<id>`; een
/// leesfout (rechten, I/O) laat het staan voor de volgende start.
struct LegacyImporter {
    let directory: URL
    let database: Database

    func importAll(into stores: DataStores) {
        importFile(.seen, into: stores.seen, as: SeenState.self)
        importFile(.history, into: stores.history, as: History.self)
        importFile(.branches, into: stores.branches, as: BranchLog.self)
        importFile(.versions, into: stores.versions, as: VersionReport.self)
        importFile(.versionHistory, into: stores.versionHistory, as: VersionHistory.self)
    }

    private var isOnDisk: Bool { database.url != nil }

    private func importFile<Value: Codable & Sendable>(
        _ name: StoreName, into store: some PersistentStore<Value>, as type: Value.Type
    ) {
        let url = directory.appending(path: name.legacyFile)
        let path = url.path(percentEncoded: false)
        guard FileManager.default.fileExists(atPath: path) else { return }
        do {
            let modified = try FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date ?? .distantFuture
            let savedAt = try database.read { try $0.savedAt(name) }
            if let savedAt, savedAt >= modified {
                // Al overgenomen; alleen het weghalen was niet gelukt.
                try retire(url, keepingCopy: false)
                return
            }
            let value: Value?
            do {
                value = try JSONFileStore<Value>(url: url).load()
            } catch is DecodingError {
                logger.error("\(name.legacyFile) onleesbaar, niet overgenomen")
                if isOnDisk { Self.moveAside(url) }
                return
            }
            if let value {
                try store.save(value)
                logger.notice("\(name.legacyFile) overgenomen in de database")
            }
            // Stond er al iets in de database, dan heeft dit bestand het vervangen: bewaar het.
            try retire(url, keepingCopy: savedAt != nil)
        } catch {
            // Het bestand blijft staan; de volgende start probeert het opnieuw.
            logger.error("\(name.legacyFile) overnemen mislukt: \(error.localizedDescription)")
        }
    }

    /// Haalt een overgenomen bestand weg, of hernoemt het naar `.bak`; nooit met een database
    /// in het geheugen, die bij afsluiten verdwijnt.
    private func retire(_ url: URL, keepingCopy: Bool) throws {
        guard isOnDisk else {
            logger.notice("\(url.lastPathComponent) blijft staan: de database staat niet op schijf")
            return
        }
        if keepingCopy {
            let backup = url.appendingPathExtension("bak")
            if FileManager.default.fileExists(atPath: backup.path(percentEncoded: false)) {
                try FileManager.default.removeItem(at: backup)
            }
            try FileManager.default.moveItem(at: url, to: backup)
        } else {
            try FileManager.default.removeItem(at: url)
        }
    }

    /// Zet een bestand opzij als `<naam>.corrupt-<tijd>-<id>`; de id houdt twee bestanden in
    /// dezelfde seconde uit elkaar.
    static func moveAside(_ url: URL) {
        let target = URL(filePath: url.path(percentEncoded: false) + corruptSuffix())
        do {
            try FileManager.default.moveItem(at: url, to: target)
            logger.notice("onleesbaar bestand bewaard als \(target.lastPathComponent)")
        } catch {
            logger.error("opzij zetten van \(url.lastPathComponent) mislukt: \(error.localizedDescription)")
        }
    }

    static func corruptSuffix() -> String {
        ".corrupt-\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString.prefix(8))"
    }
}
