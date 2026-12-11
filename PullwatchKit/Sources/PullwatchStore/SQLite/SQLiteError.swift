import Foundation
import SQLite3

/// Een fout van SQLite met zijn resultaatcode en melding, en de opdracht waarbij hij optrad.
public struct SQLiteError: Error, Equatable, CustomStringConvertible {
    /// De uitgebreide resultaatcode (`sqlite3_extended_errcode`).
    public let code: Int32
    public let message: String
    public let sql: String?

    init(code: Int32, message: String, sql: String? = nil) {
        self.code = code
        self.message = message
        self.sql = sql
    }

    init(code: Int32, connection: OpaquePointer?, sql: String? = nil) {
        let message = connection.flatMap { sqlite3_errmsg($0) }.map { String(cString: $0) } ?? String(cString: sqlite3_errstr(code))
        self.init(code: connection.map { sqlite3_extended_errcode($0) } ?? code, message: message, sql: sql)
    }

    /// Het bestand is geen database of is beschadigd: opzij zetten en opnieuw beginnen.
    public var isCorruption: Bool {
        let primary = code & 0xFF
        return primary == SQLITE_CORRUPT || primary == SQLITE_NOTADB
    }

    public var description: String {
        if let sql { "SQLite \(code): \(message) (\(sql))" } else { "SQLite \(code): \(message)" }
    }
}
