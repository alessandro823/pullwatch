import Foundation
import PullwatchCore

nonisolated private let logger = Log(category: "store")

/// Neemt de JSON-bestanden van vóór de database één keer over (`history.json`, `branches.json`,
/// `seen.json`, `versions.json`, `version-history.json`) en verwijdert ze daarna, zodat er
/// geen twee waarheden naast elkaar staan. Een bestand dat nieuwer is dan de laatste
/// schrijfbeurt in de database (een oudere Pullwatch draaide even) wordt opnieuw overgenomen.
/// Een onleesbaar bestand gaat opzij als `<naam>.corrupt-<tijd>`, zoals de app altijd deed.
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
                // Al overgenomen; alleen het verwijderen was niet gelukt.
                try FileManager.default.removeItem(at: url)
                return
            }
            let value: Value?
            do {
                value = try JSONFileStore<Value>(url: url).load()
            } catch {
                logger.error("\(name.legacyFile) onleesbaar, niet overgenomen: \(error.localizedDescription)")
                moveAside(url)
                return
            }
            if let value {
                try store.save(value)
                logger.notice("\(name.legacyFile) overgenomen in de database")
            }
            try FileManager.default.removeItem(at: url)
        } catch {
            // Het bestand blijft staan; de volgende start probeert het opnieuw.
            logger.error("\(name.legacyFile) overnemen mislukt: \(error.localizedDescription)")
        }
    }

    private func moveAside(_ url: URL) {
        let timestamp = Int(Date().timeIntervalSince1970)
        let target = url.deletingLastPathComponent().appending(path: "\(url.lastPathComponent).corrupt-\(timestamp)")
        do {
            try FileManager.default.moveItem(at: url, to: target)
            logger.notice("onleesbaar bestand bewaard als \(target.lastPathComponent)")
        } catch {
            logger.error("opzij zetten van \(url.lastPathComponent) mislukt: \(error.localizedDescription)")
        }
    }
}
