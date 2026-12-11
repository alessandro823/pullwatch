import Foundation
import PullwatchCore

nonisolated private let logger = Log(category: "store")

/// Hoe een waarde van type `Row` in één tabel staat: de sleutelkolom, de volgorde, de andere
/// kolommen, en hoe een rij gelezen en geschreven wordt.
struct TableLayout<Row: Equatable & Sendable>: Sendable {
    enum Order: Sendable {
        /// Geen volgorde: een woordenboek.
        case none
        /// De lijst staat nieuwste eerst; een nieuw item vooraan houdt de positie van de rest.
        case newestFirst
        /// De lijst staat oudste eerst; een nieuw item achteraan houdt de positie van de rest.
        case oldestFirst
    }

    /// Voor een rij die helemaal in één kolom als JSON staat: die kolom, en hoe een JSON-array
    /// van zulke rijen in één keer gedecodeerd wordt.
    struct Bulk: Sendable {
        let column: String
        let decode: @Sendable (Data, JSONDecoder) throws -> [Row]
    }

    let table: String
    let key: String
    let order: Order
    /// De kolommen naast de sleutel en `position`, in de volgorde van `values` en `read`.
    let columns: [String]
    let values: @Sendable (Row, JSONEncoder) throws -> [SQLiteValue]
    /// Leest de kolommen van `columns`, vanaf kolom 0.
    let read: @Sendable (SQLiteRow, JSONDecoder) throws -> Row
    let bulk: Bulk?

    init(
        table: String, key: String, order: Order, columns: [String],
        values: @escaping @Sendable (Row, JSONEncoder) throws -> [SQLiteValue],
        read: @escaping @Sendable (SQLiteRow, JSONDecoder) throws -> Row, bulk: Bulk? = nil
    ) {
        self.table = table
        self.key = key
        self.order = order
        self.columns = columns
        self.values = values
        self.read = read
        self.bulk = bulk
    }

    /// De volgorde in SQL; een woordenboek op rowid, zodat twee queries dezelfde volgorde geven.
    var orderBy: String {
        switch order {
        case .none: "rowid"
        case .newestFirst: "position DESC"
        case .oldestFirst: "position ASC"
        }
    }
}

extension TableLayout where Row: Codable {
    /// Een rij die helemaal als JSON in `json` staat, met `derived` als kolommen ernaast om in
    /// SQL op te zoeken, te sorteren of te prunen. Een hele tabel laadt met één decodeerbeurt.
    static func codable(
        table: String, key: String = "key", order: Order = .none, derived: [String] = [], json: String,
        values derivedValues: @escaping @Sendable (Row) -> [SQLiteValue] = { _ in [] }
    ) -> TableLayout {
        let index = Int32(derived.count)
        return TableLayout(
            table: table, key: key, order: order, columns: derived + [json],
            values: { row, encoder in derivedValues(row) + [try encoder.column(row)] },
            read: { row, decoder in try decoder.column(Row.self, row, index) },
            bulk: Bulk(column: json, decode: { data, decoder in try decoder.decode([Row].self, from: data) })
        )
    }
}

/// Een tabel met wat er volgens de laatste lees- of schrijfbeurt in staat. Bewaren vergelijkt de
/// nieuwe rijen daarmee en schrijft alleen wat veranderde: een PR als gelezen markeren is één
/// rij, niet de hele geschiedenis opnieuw. Alleen een rij die echt veranderde wordt naar JSON
/// gecodeerd; een rij die alleen opschoof krijgt een nieuwe `position`.
struct TableMirror<Row: Equatable & Sendable>: Sendable {
    struct Stored: Sendable {
        let position: Int
        /// `nil`: de rij stond er, maar was niet te lezen. De volgende schrijfbeurt ruimt hem op.
        let row: Row?
    }

    private typealias Loaded = (key: String, position: Int, row: Row?)

    let layout: TableLayout<Row>
    private(set) var stored: [String: Stored] = [:]

    init(_ layout: TableLayout<Row>) {
        self.layout = layout
    }

    // MARK: - Lezen

    /// Leest alle rijen in hun volgorde, met de spiegel die ze onthoudt.
    func loaded(_ connection: Connection, decoder: JSONDecoder) throws -> (rows: [Row], mirror: TableMirror) {
        let result = try loadedWithKeys(connection, decoder: decoder)
        return (result.rows.map(\.row), result.mirror)
    }

    /// Zoals `loaded`, met de sleutel van elke rij (de woordenboeken van `SeenState`).
    func loadedWithKeys(_ connection: Connection, decoder: JSONDecoder) throws -> (rows: [(key: String, row: Row)], mirror: TableMirror) {
        let rows: [Loaded]
        if let bulk = layout.bulk, let fast = try? loadedInBulk(connection, bulk, decoder: decoder) {
            rows = fast
        } else {
            rows = try loadedPerRow(connection, decoder: decoder)
        }
        var mirror = self
        mirror.stored = Dictionary(
            rows.map { ($0.key, Stored(position: $0.position, row: $0.row)) }, uniquingKeysWith: { first, _ in first }
        )
        let readable = rows.compactMap { element in element.row.map { (key: element.key, row: $0) } }
        if readable.count < rows.count {
            logger.error("\(rows.count - readable.count) rijen van \(layout.table) onleesbaar, overgeslagen")
        }
        return (readable, mirror)
    }

    /// Rijen per keer in het geheugen bij het laden: genoeg om de vaste kosten van een
    /// decodeerbeurt te delen, weinig genoeg om de piek laag te houden.
    static var chunkSize: Int { 1000 }

    /// De JSON van de rijen plakt hier aan elkaar tot arrays van `chunkSize` en gaat zo door één
    /// `JSONDecoder`: een decoder per rij kost bij duizenden rijen meer dan het lezen zelf, en
    /// alles in één array zette tientallen megabytes tekst tegelijk in het geheugen. Faalt als één
    /// rij niet te lezen is; dan leest `loadedPerRow` ze één voor één.
    private func loadedInBulk(_ connection: Connection, _ bulk: TableLayout<Row>.Bulk, decoder: JSONDecoder) throws -> [Loaded] {
        var loaded: [Loaded] = []
        var keys: [(key: String, position: Int)] = []
        var chunk = Data("[".utf8)
        func decodeChunk() throws {
            guard !keys.isEmpty else { return }
            chunk.append(UInt8(ascii: "]"))
            let rows = try bulk.decode(chunk, decoder)
            guard rows.count == keys.count else { throw CocoaError(.coderReadCorrupt) }
            loaded.append(contentsOf: zip(keys, rows).map { ($0.key, $0.position, $1) })
            keys.removeAll(keepingCapacity: true)
            chunk = Data("[".utf8)
        }
        try connection.query(
            "SELECT \(layout.key), \(positionColumn), \(bulk.column) FROM \(layout.table) ORDER BY \(layout.orderBy)"
        ) { row in
            if !keys.isEmpty { chunk.append(UInt8(ascii: ",")) }
            keys.append((row.string(0), Int(row.int(1))))
            row.append(2, to: &chunk)
            if keys.count == Self.chunkSize { try decodeChunk() }
        }
        try decodeChunk()
        return loaded
    }

    /// Eén rij tegelijk; een rij die niet te decoderen is (een nieuwere app schreef hem, of hij
    /// is beschadigd) wordt overgeslagen, niet de hele tabel.
    private func loadedPerRow(_ connection: Connection, decoder: JSONDecoder) throws -> [Loaded] {
        let layout = layout
        let keyColumn = Int32(layout.columns.count)
        let columns = layout.columns.joined(separator: ", ")
        var rows: [Loaded] = []
        try connection.query(
            "SELECT \(columns), \(layout.key), \(positionColumn) FROM \(layout.table) ORDER BY \(layout.orderBy)"
        ) { sqlRow in
            rows.append((sqlRow.string(keyColumn), Int(sqlRow.int(keyColumn + 1)), try? layout.read(sqlRow, decoder)))
        }
        return rows
    }

    private var positionColumn: String {
        layout.order == .none ? "0" : "position"
    }

    // MARK: - Schrijven

    /// Maakt de tabel gelijk aan `rows` met zo weinig mogelijk schrijfwerk en geeft de spiegel
    /// van de nieuwe stand. Een dubbele sleutel telt één keer, de eerste. Een rij die bij het
    /// lezen onleesbaar was (een nieuwere app schreef hem) blijft staan: alleen een rij met
    /// dezelfde sleutel vervangt hem. Hoort binnen een transactie (`Database.write`); gaat die
    /// mis, dan blijft de vorige spiegel gelden.
    func synced(_ rows: some Collection<(key: String, row: Row)>, _ connection: Connection, encoder: JSONEncoder) throws -> TableMirror {
        let layout = layout
        let upsert = upsertSQL
        var seen = Set<String>()
        seen.reserveCapacity(rows.count)
        let unique = rows.filter { seen.insert($0.key).inserted }
        let positions = positions(for: unique.map(\.key))
        var next: [String: Stored] = [:]
        next.reserveCapacity(unique.count + stored.count)
        for (element, position) in zip(unique, positions) {
            next[element.key] = Stored(position: position, row: element.row)
            let old = stored[element.key]
            if let old, old.row == element.row {
                if old.position != position {
                    try connection.run(
                        "UPDATE \(layout.table) SET position = ?1 WHERE \(layout.key) = ?2",
                        [.integer(Int64(position)), .text(element.key)]
                    )
                }
                continue
            }
            var values: [SQLiteValue] = [.text(element.key)]
            if layout.order != .none { values.append(.integer(Int64(position))) }
            values += try layout.values(element.row, encoder)
            try connection.run(upsert, values)
        }
        for (key, old) in stored where next[key] == nil {
            guard old.row != nil else {
                next[key] = old
                continue
            }
            try connection.run("DELETE FROM \(layout.table) WHERE \(layout.key) = ?1", [.text(key)])
        }
        var mirror = self
        mirror.stored = next
        return mirror
    }

    /// De `position` van elke sleutel, in de volgorde van de lijst. Een rij houdt zijn oude
    /// positie zolang die nog in de volgorde past; alleen wat nieuw is of verschoof krijgt een
    /// nieuwe, één hoger dan de rij eronder. Zo schrijft een nieuw item bovenaan één rij en
    /// oude items die onderaan wegvallen alleen hun `DELETE`, ook bij tienduizenden rijen.
    private func positions(for keys: [String]) -> [Int] {
        guard layout.order != .none else { return Array(repeating: 0, count: keys.count) }
        // Van laag naar hoog: nieuwste eerst loopt van achteren naar voren, oudste eerst van voren.
        let ascending = layout.order == .newestFirst ? Array(keys.indices.reversed()) : Array(keys.indices)
        var positions = Array(repeating: 0, count: keys.count)
        var previous = Int.min
        for index in ascending {
            let kept = stored[keys[index]]?.position
            let position = if let kept, kept > previous { kept } else { previous == Int.min ? 0 : previous + 1 }
            positions[index] = position
            previous = position
        }
        return positions
    }

    /// Een upsert die de rij op zijn plek laat (zelfde rowid), in plaats van hem te verwijderen
    /// en achteraan opnieuw toe te voegen zoals `INSERT OR REPLACE` doet.
    private var upsertSQL: String {
        var columns = [layout.key]
        if layout.order != .none { columns.append("position") }
        columns += layout.columns
        let parameters = (1...columns.count).map { "?\($0)" }.joined(separator: ", ")
        let updates = columns.dropFirst().map { "\($0) = excluded.\($0)" }.joined(separator: ", ")
        return "INSERT INTO \(layout.table) (\(columns.joined(separator: ", "))) VALUES (\(parameters)) "
            + "ON CONFLICT(\(layout.key)) DO UPDATE SET \(updates)"
    }
}

// MARK: - JSON in een kolom

extension JSONEncoder {
    /// Codeert zoals de JSON-bestanden van vóór de database: dezelfde datums, compact.
    static func store() -> JSONEncoder {
        JSONEncoder()
    }

    func column(_ value: some Encodable) throws -> SQLiteValue {
        .json(try encode(value))
    }
}

extension JSONDecoder {
    static func store() -> JSONDecoder {
        JSONDecoder()
    }

    func column<T: Decodable>(_ type: T.Type, _ row: SQLiteRow, _ column: Int32) throws -> T {
        try decode(type, from: row.data(column))
    }
}
