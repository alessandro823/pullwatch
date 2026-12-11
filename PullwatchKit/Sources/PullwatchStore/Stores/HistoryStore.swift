public import PullwatchCore
import Foundation

/// De geschiedenis (`History`) in de tabel `history_item`, één rij per pull request of tag.
/// Een PR als gelezen markeren schrijft die ene rij; een nieuw item vooraan schrijft alleen
/// dat item.
public final class HistoryStore: PersistentStore {
    private let table: ListTable<History, HistoryItem>

    init(database: Database) {
        table = ListTable(
            .history, layout: Self.layout, database: database,
            rows: { $0.items.map { (key: $0.id, row: $0) } }, value: { History(items: $0) }
        )
    }

    public func load() throws -> History? {
        try table.load()
    }

    public func save(_ history: History) throws {
        try table.save(history)
    }

    static let layout = TableLayout<HistoryItem>.codable(
        table: "history_item", key: "id", order: .newestFirst,
        derived: ["kind", "account_id", "repo", "detected_at", "is_read"], json: "item",
        values: { item in
            [
                .text(item.entry.kind.rawValue), .text(item.entry.accountId.uuidString), .text(item.entry.repo),
                .date(item.detectedAt), .bool(item.isRead),
            ]
        }
    )
}
