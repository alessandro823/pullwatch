public import PullwatchCore
import Foundation

/// De pushes naar branches (`BranchLog`) in de tabel `branch_push`, één rij per push.
public final class BranchLogStore: PersistentStore {
    private let table: ListTable<BranchLog, BranchPush>

    init(database: Database) {
        table = ListTable(
            .branches, layout: Self.layout, database: database,
            rows: { $0.pushes.map { (key: $0.id, row: $0) } }, value: { BranchLog(pushes: $0) }
        )
    }

    public func load() throws -> BranchLog? {
        try table.load()
    }

    public func save(_ log: BranchLog) throws {
        try table.save(log)
    }

    static let layout = TableLayout<BranchPush>.codable(
        table: "branch_push", key: "id", order: .newestFirst,
        derived: ["account_id", "repo", "branch", "pushed_at"], json: "push",
        values: { push in [.text(push.accountId.uuidString), .text(push.repo), .text(push.branch), .date(push.pushedAt)] }
    )
}
