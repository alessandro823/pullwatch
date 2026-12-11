public import PullwatchCore
import Foundation
import Synchronization

/// De stand van de poll-engine (`SeenState`): elk woordenboek een eigen tabel, met de sleutel
/// en de datum waarop het geprunet wordt als kolommen. De engine bewaart na elke poll; alleen wat
/// die poll veranderde wordt geschreven, niet meer 12 MB per keer.
public final class SeenStateStore: PersistentStore {
    private let database: Database
    private let mirrors = Mutex(Mirrors())

    init(database: Database) {
        self.database = database
    }

    public func load() throws -> SeenState? {
        try mirrors.withLock { mirrors in
            let current = mirrors
            let result = try InternTable.$current.withValue(InternTable()) {
                try database.read { connection -> (state: SeenState, mirrors: Mirrors)? in
                guard try connection.savedAt(.seen) != nil else { return nil }
                let decoder = JSONDecoder.store()
                var next = current
                var state = SeenState()
                state.seen = try next.seen.loadDictionary(connection, decoder)
                state.lastSettings = try next.lastSettings.loadDictionary(connection, decoder)
                state.tagSeeded = try next.tagSeeded.loadDictionary(connection, decoder)
                state.syncMarks = try next.syncMarks.loadDictionary(connection, decoder)
                state.coAuthors = try next.coAuthors.loadDictionary(connection, decoder)
                state.tagFingerprints = try next.tagFingerprints.loadDictionary(connection, decoder)
                state.checks = try next.checks.loadDictionary(connection, decoder)
                state.reviews = try next.reviews.loadDictionary(connection, decoder)
                state.queued = try next.queued.loadDictionary(connection, decoder)
                state.branchHeads = try next.branchHeads.loadDictionary(connection, decoder)
                state.repoBranches = try next.repoBranches.loadDictionary(connection, decoder)
                return (state, next)
                }
            }
            guard let result else { return nil }
            mirrors = result.mirrors
            return result.state
        }
    }

    public func save(_ state: SeenState) throws {
        try mirrors.withLock { mirrors in
            let current = mirrors
            mirrors = try database.write { connection in
                let encoder = JSONEncoder.store()
                var next = current
                try next.seen.syncDictionary(state.seen, connection, encoder)
                try next.lastSettings.syncDictionary(state.lastSettings, connection, encoder)
                try next.tagSeeded.syncDictionary(state.tagSeeded, connection, encoder)
                try next.syncMarks.syncDictionary(state.syncMarks, connection, encoder)
                try next.coAuthors.syncDictionary(state.coAuthors, connection, encoder)
                try next.tagFingerprints.syncDictionary(state.tagFingerprints, connection, encoder)
                try next.checks.syncDictionary(state.checks, connection, encoder)
                try next.reviews.syncDictionary(state.reviews, connection, encoder)
                try next.queued.syncDictionary(state.queued, connection, encoder)
                try next.branchHeads.syncDictionary(state.branchHeads, connection, encoder)
                try next.repoBranches.syncDictionary(state.repoBranches, connection, encoder)
                try connection.markSaved(.seen)
                return next
            }
        }
    }

    /// Eén tabel per woordenboek van `SeenState`.
    private struct Mirrors: Sendable {
        var seen = TableMirror(TableLayout<Date>(
            table: "seen_key", key: "key", order: .none, columns: ["seen_at"],
            values: { date, _ in [.date(date)] }, read: { row, _ in row.date(0) }
        ))
        var lastSettings = TableMirror(.json(FilterSettings.self, table: "account_filter", key: "account", column: "settings"))
        var tagSeeded = TableMirror(TableLayout<Date>(
            table: "tag_repo", key: "key", order: .none, columns: ["seeded_at"],
            values: { date, _ in [.date(date)] }, read: { row, _ in row.date(0) }
        ))
        var syncMarks = TableMirror(.json(SyncMark.self, table: "sync_mark", key: "account", column: "mark"))
        var coAuthors = TableMirror(.json(CoAuthorMark.self, table: "pr_co_authors", column: "mark", at: \.at))
        var tagFingerprints = TableMirror(TableLayout<String>(
            table: "tag_fingerprint", key: "key", order: .none, columns: ["fingerprint"],
            values: { text, _ in [.text(text)] }, read: { row, _ in row.string(0) }
        ))
        var checks = TableMirror(.json(CheckMark.self, table: "pr_checks", column: "mark", at: \.at))
        var reviews = TableMirror(.json(ReviewMark.self, table: "pr_reviews", column: "mark", at: \.at))
        var queued = TableMirror(TableLayout<QueueMark>(
            table: "pr_queue", key: "key", order: .none, columns: ["kind", "at"],
            values: { mark, _ in [.text(mark.kind.rawValue), .date(mark.at)] },
            read: { row, _ in
                guard let kind = MergeQueueEntry.Kind(rawValue: row.string(0)) else {
                    throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "onbekende soort rij: \(row.string(0))"))
                }
                return QueueMark(kind: kind, at: row.date(1))
            }
        ))
        var branchHeads = TableMirror(.json(BranchHeads.self, table: "branch_heads", column: "heads", at: \.seenAt, atColumn: "seen_at"))
        var repoBranches = TableMirror(.json(RepoBranches.self, table: "repo_branches", column: "tree", at: \.checkedAt, atColumn: "checked_at"))
    }
}

// MARK: - Woordenboeken

extension TableLayout where Row: Codable {
    /// Een sleutel en de waarde als JSON.
    static func json(_ type: Row.Type, table: String, key: String, column: String) -> TableLayout {
        .codable(table: table, key: key, json: column)
    }

    /// Een sleutel, de datum waarop de rij geprunet wordt, en de waarde als JSON.
    static func json(
        _ type: Row.Type, table: String, column: String, at date: @escaping @Sendable (Row) -> Date, atColumn: String = "at"
    ) -> TableLayout {
        .codable(table: table, derived: [atColumn], json: column, values: { [.date(date($0))] })
    }
}

extension TableMirror {
    /// Leest de tabel als woordenboek en onthoudt hem.
    mutating func loadDictionary(_ connection: Connection, _ decoder: JSONDecoder) throws -> [String: Row] {
        let result = try loadedWithKeys(connection, decoder: decoder)
        self = result.mirror
        return Dictionary(result.rows.map { ($0.key, $0.row) }, uniquingKeysWith: { first, _ in first })
    }

    mutating func syncDictionary(_ dictionary: [String: Row], _ connection: Connection, _ encoder: JSONEncoder) throws {
        self = try synced(dictionary.lazy.map { (key: $0.key, row: $0.value) }, connection, encoder: encoder)
    }
}
