public import Foundation

/// Een waarde voor een parameter van een SQL-opdracht. `json` is tekst in UTF-8 die als bytes
/// gebonden wordt, zonder omweg via `String`: de JSON-functies van SQLite lezen hem gewoon.
public enum SQLiteValue: Sendable, Equatable {
    case null
    case integer(Int64)
    case real(Double)
    case text(String)
    case json(Data)

    /// Een datum als seconden sinds 1970, zodat hij in SQL leesbaar en sorteerbaar is.
    static func date(_ date: Date) -> SQLiteValue {
        .real(date.timeIntervalSince1970)
    }

    static func bool(_ value: Bool) -> SQLiteValue {
        .integer(value ? 1 : 0)
    }
}
