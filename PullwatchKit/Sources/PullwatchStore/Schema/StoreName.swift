import Foundation

/// De opslagen in de database, met het JSON-bestand van vóór de database dat ze vervangen.
enum StoreName: String, CaseIterable, Sendable {
    case history
    case branches
    case seen
    case versions
    case versionHistory = "version-history"

    /// Het bestand in de datamap dat `LegacyImporter` één keer overneemt.
    var legacyFile: String { "\(rawValue).json" }
}

extension Connection {
    /// Wanneer `name` het laatst bewaard is; `nil` als nog nooit.
    func savedAt(_ name: StoreName) throws -> Date? {
        var date: Date?
        try query("SELECT saved_at FROM saved_value WHERE name = ?1", [.text(name.rawValue)]) { row in
            date = row.date(0)
        }
        return date
    }

    func markSaved(_ name: StoreName, at date: Date = Date()) throws {
        try run("INSERT OR REPLACE INTO saved_value (name, saved_at) VALUES (?1, ?2)", [.text(name.rawValue), .date(date)])
    }
}
