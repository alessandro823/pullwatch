import Foundation
import SQLite3

/// De huidige rij van een lopende query. Alleen geldig binnen de closure die hem krijgt:
/// de volgende stap van de opdracht overschrijft hem.
struct SQLiteRow {
    let statement: OpaquePointer

    func isNull(_ column: Int32) -> Bool {
        sqlite3_column_type(statement, column) == SQLITE_NULL
    }

    func string(_ column: Int32) -> String {
        guard let text = sqlite3_column_text(statement, column) else { return "" }
        return String(cString: text)
    }

    func optionalString(_ column: Int32) -> String? {
        isNull(column) ? nil : string(column)
    }

    func int(_ column: Int32) -> Int64 {
        sqlite3_column_int64(statement, column)
    }

    func double(_ column: Int32) -> Double {
        sqlite3_column_double(statement, column)
    }

    func date(_ column: Int32) -> Date {
        Date(timeIntervalSince1970: double(column))
    }

    func bool(_ column: Int32) -> Bool {
        int(column) != 0
    }

    /// De bytes van een tekst- of blobkolom, zonder omweg via `String` (JSON).
    func data(_ column: Int32) -> Data {
        // Eerst de pointer, dan de lengte: zo schrijft de documentatie van SQLite het voor.
        guard let bytes = sqlite3_column_blob(statement, column) else { return Data() }
        return Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, column)))
    }

    /// Plakt de bytes van een tekst- of blobkolom achter `data`, zonder tussenkopie.
    func append(_ column: Int32, to data: inout Data) {
        guard let bytes = sqlite3_column_blob(statement, column) else { return }
        data.append(bytes.assumingMemoryBound(to: UInt8.self), count: Int(sqlite3_column_bytes(statement, column)))
    }
}
