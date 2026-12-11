import Foundation
import PullwatchCore
import Synchronization

/// Een waarde die een lijst van rijen in één tabel is (de geschiedenis, de branch-log, de
/// momentopnames): `rows` haalt de rijen met hun sleutel uit de waarde, `value` maakt de waarde
/// weer van de rijen in hun volgorde.
final class ListTable<Value: Sendable, Row: Equatable & Sendable>: Sendable {
    private let name: StoreName
    private let database: Database
    private let mirror: Mutex<TableMirror<Row>>
    private let rows: @Sendable (Value) -> [(key: String, row: Row)]
    private let value: @Sendable ([Row]) -> Value

    init(
        _ name: StoreName, layout: TableLayout<Row>, database: Database,
        rows: @escaping @Sendable (Value) -> [(key: String, row: Row)], value: @escaping @Sendable ([Row]) -> Value
    ) {
        self.name = name
        self.database = database
        self.mirror = Mutex(TableMirror(layout))
        self.rows = rows
        self.value = value
    }

    func load() throws -> Value? {
        let name = name
        return try mirror.withLock { mirror in
            let current = mirror
            // Eén tabel per lading: gelijke URL's en namen delen hun opslag (`InternTable`).
            let result = try InternTable.$current.withValue(InternTable()) {
                try database.read { connection -> (rows: [Row], mirror: TableMirror<Row>)? in
                    guard try connection.savedAt(name) != nil else { return nil }
                    return try current.loaded(connection, decoder: .store())
                }
            }
            guard let result else { return nil }
            mirror = result.mirror
            return value(result.rows)
        }
    }

    func save(_ value: Value) throws {
        let name = name
        let rows = rows(value)
        try mirror.withLock { mirror in
            let current = mirror
            mirror = try database.write { connection in
                let next = try current.synced(rows, connection, encoder: .store())
                try connection.markSaved(name)
                return next
            }
        }
    }
}
