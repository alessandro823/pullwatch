public import PullwatchCore
import Foundation

/// De momentopnames van de versiechecks (`VersionHistory`) in `version_snapshot`, één rij per
/// check. Een nieuwe opname schrijft één rij; de oudste die eraf valt is één `DELETE`.
public final class VersionHistoryStore: PersistentStore {
    private let table: ListTable<VersionHistory, VersionSnapshot>

    init(database: Database) {
        table = ListTable(
            .versionHistory, layout: Self.layout, database: database,
            rows: { $0.snapshots.map { (key: Self.key($0), row: $0) } }, value: { VersionHistory(snapshots: $0) }
        )
    }

    public func load() throws -> VersionHistory? {
        try table.load()
    }

    public func save(_ history: VersionHistory) throws {
        try table.save(history)
    }

    /// Het tijdstip van de check, exact: twee checks op hetzelfde moment bestaan niet.
    private static func key(_ snapshot: VersionSnapshot) -> String {
        String(snapshot.checkedAt.timeIntervalSinceReferenceDate)
    }

    static let layout = TableLayout<VersionSnapshot>.codable(
        table: "version_snapshot", key: "id", order: .oldestFirst, derived: ["checked_at"], json: "snapshot",
        values: { snapshot in [.date(snapshot.checkedAt)] }
    )
}
