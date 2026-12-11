import Foundation
import PullwatchCore
import SQLite3

nonisolated private let logger = Log(category: "store")

/// Eén verbinding met een SQLite-database, rechtstreeks op de C-API van het systeem
/// (`libsqlite3`). Niet `Sendable`: alleen `Database` raakt hem aan, achter zijn slot.
/// Opdrachten worden één keer voorbereid en daarna hergebruikt; dat scheelt bij duizenden
/// rijen het meeste werk.
final class Connection {
    private let handle: OpaquePointer
    private var statements: [String: OpaquePointer] = [:]

    /// `nil` opent een database in het geheugen (tests).
    init(url: URL?) throws {
        var handle: OpaquePointer?
        let path = url?.path(percentEncoded: false) ?? ":memory:"
        // NOMUTEX: `Database` houdt zelf het slot; SQLite hoeft het niet nog eens te doen.
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_NOMUTEX
        let result = sqlite3_open_v2(path, &handle, flags, nil)
        guard result == SQLITE_OK, let handle else {
            let error = SQLiteError(code: result, connection: handle)
            sqlite3_close_v2(handle)
            throw error
        }
        self.handle = handle
        sqlite3_extended_result_codes(handle, 1)
        do {
            // Een tweede proces (een tweede kopie van de app in de tests) wacht even in plaats van te falen.
            sqlite3_busy_timeout(handle, 5_000)
            try execute("PRAGMA journal_mode = WAL")
            // Met WAL is NORMAL veilig: bij stroomuitval gaat hoogstens de laatste transactie verloren.
            try execute("PRAGMA synchronous = NORMAL")
            try execute("PRAGMA foreign_keys = ON")
            // Raakt het bestand zelf: een beschadigd bestand faalt hier, niet pas bij de eerste query.
            try execute("SELECT count(*) FROM sqlite_schema")
        } catch {
            sqlite3_close_v2(handle)
            throw error
        }
    }

    deinit {
        for statement in statements.values {
            sqlite3_finalize(statement)
        }
        sqlite3_close_v2(handle)
    }

    // MARK: - Opdrachten

    /// Voert één of meer opdrachten zonder parameters uit (schema, pragma's).
    func execute(_ sql: String) throws {
        var message: UnsafeMutablePointer<CChar>?
        let result = sqlite3_exec(handle, sql, nil, nil, &message)
        guard result == SQLITE_OK else {
            let text = message.map { String(cString: $0) } ?? String(cString: sqlite3_errstr(result))
            sqlite3_free(message)
            throw SQLiteError(code: sqlite3_extended_errcode(handle), message: text, sql: sql)
        }
    }

    /// Voert één opdracht uit met `values` als parameters (`?1`, `?2`, …).
    func run(_ sql: String, _ values: [SQLiteValue] = []) throws {
        let statement = try prepared(sql, values)
        defer { release(statement, sql) }
        var result = sqlite3_step(statement)
        while result == SQLITE_ROW {
            result = sqlite3_step(statement)
        }
        guard result == SQLITE_DONE else { throw SQLiteError(code: result, connection: handle, sql: sql) }
    }

    /// Loopt de rijen van een query langs.
    func query(_ sql: String, _ values: [SQLiteValue] = [], _ body: (SQLiteRow) throws -> Void) throws {
        let statement = try prepared(sql, values)
        defer { release(statement, sql) }
        while true {
            let result = sqlite3_step(statement)
            if result == SQLITE_DONE { return }
            guard result == SQLITE_ROW else { throw SQLiteError(code: result, connection: handle, sql: sql) }
            try body(SQLiteRow(statement: statement))
        }
    }

    /// De eerste kolom van de eerste rij als getal, of `nil` zonder rij.
    func scalar(_ sql: String, _ values: [SQLiteValue] = []) throws -> Int64? {
        var value: Int64?
        try query(sql, values) { row in
            if value == nil { value = row.int(0) }
        }
        return value
    }

    /// Het aantal rijen dat deze verbinding sinds het openen schreef (tests: alleen wat veranderde).
    var totalChanges: Int {
        Int(sqlite3_total_changes64(handle))
    }

    /// Het schemanummer in de kop van het bestand (`PRAGMA user_version`).
    var userVersion: Int {
        get throws { Int(try scalar("PRAGMA user_version") ?? 0) }
    }

    func setUserVersion(_ version: Int) throws {
        try execute("PRAGMA user_version = \(version)")
    }

    // MARK: - Transacties

    /// Alles in `body` wordt samen bewaard, of bij een fout niets ervan.
    func transaction<T>(_ body: () throws -> T) throws -> T {
        // IMMEDIATE: de schrijfvergrendeling meteen, zodat een tweede schrijver wacht in plaats
        // van halverwege SQLITE_BUSY te krijgen.
        try execute("BEGIN IMMEDIATE")
        do {
            let value = try body()
            try execute("COMMIT")
            return value
        } catch {
            do {
                try execute("ROLLBACK")
            } catch let rollback {
                // SQLite rolt zelf terug als de verbinding sluit; dit hoort in het log, niet te verdwijnen.
                logger.error("ROLLBACK mislukt na \(error.localizedDescription): \(rollback.localizedDescription)")
            }
            throw error
        }
    }

    // MARK: - Voorbereiden en binden

    /// De bewaarde opdracht voor `sql`, of een eigen als die nog loopt (dezelfde query binnen
    /// zijn eigen rijen): de bewaarde opnieuw beginnen zou de buitenste halverwege resetten.
    private func prepared(_ sql: String, _ values: [SQLiteValue]) throws -> OpaquePointer {
        let statement: OpaquePointer
        if let cached = statements[sql], sqlite3_stmt_busy(cached) == 0 {
            statement = cached
        } else {
            var made: OpaquePointer?
            let flags = statements[sql] == nil ? UInt32(SQLITE_PREPARE_PERSISTENT) : 0
            let result = sqlite3_prepare_v3(handle, sql, -1, flags, &made, nil)
            guard result == SQLITE_OK, let made else { throw SQLiteError(code: result, connection: handle, sql: sql) }
            if statements[sql] == nil { statements[sql] = made }
            statement = made
        }
        do {
            try bind(values, to: statement, sql: sql)
        } catch {
            release(statement, sql)
            throw error
        }
        return statement
    }

    /// Reset een bewaarde opdracht voor de volgende keer; een eigen opdracht verdwijnt.
    private func release(_ statement: OpaquePointer, _ sql: String) {
        if statements[sql] == statement {
            sqlite3_reset(statement)
        } else {
            sqlite3_finalize(statement)
        }
    }

    private func bind(_ values: [SQLiteValue], to statement: OpaquePointer, sql: String) throws {
        sqlite3_clear_bindings(statement)
        for (offset, value) in values.enumerated() {
            let index = Int32(offset + 1)
            let result: Int32 = switch value {
            case .null:
                sqlite3_bind_null(statement, index)
            case .integer(let number):
                sqlite3_bind_int64(statement, index, number)
            case .real(let number):
                sqlite3_bind_double(statement, index, number)
            case .text(let text):
                sqlite3_bind_text(statement, index, text, -1, Self.transient)
            case .json(let data):
                data.withUnsafeBytes { bytes in
                    sqlite3_bind_text(statement, index, bytes.baseAddress, Int32(bytes.count), Self.transient)
                }
            }
            guard result == SQLITE_OK else { throw SQLiteError(code: result, connection: handle, sql: sql) }
        }
    }

    /// SQLite maakt een eigen kopie van de waarde (`SQLITE_TRANSIENT`); de Swift-buffer
    /// bestaat alleen zolang de aanroep duurt.
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
}
