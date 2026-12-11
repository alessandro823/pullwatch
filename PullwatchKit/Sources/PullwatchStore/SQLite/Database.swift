public import Foundation
import Synchronization

/// De database van Pullwatch: één verbinding achter een slot, met het schema bijgewerkt
/// (`Schema`). Lezen en schrijven kan vanaf elke thread; elke schrijfbeurt is één transactie.
public final class Database: Sendable {
    private let connection: Mutex<Connection>
    /// Het bestand; `nil` in het geheugen.
    public let url: URL?

    /// Opent of maakt het bestand en brengt het schema op de huidige versie.
    public init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let connection = try Connection(url: url)
        try Schema.migrate(connection)
        self.connection = Mutex(connection)
        self.url = url
    }

    /// Een lege database in het geheugen, voor de tests.
    public static func inMemory() throws -> Database {
        try Database(memory: ())
    }

    private init(memory: Void) throws {
        let connection = try Connection(url: nil)
        try Schema.migrate(connection)
        self.connection = Mutex(connection)
        self.url = nil
    }

    /// Leest zonder transactie; elke opdracht ziet een samenhangende stand. `body` is
    /// `@Sendable`, zodat de verbinding nergens buiten het slot terecht kan komen.
    func read<T: Sendable>(_ body: @Sendable (Connection) throws -> T) throws -> T {
        try connection.withLock { connection in
            try body(connection)
        }
    }

    /// Schrijft alles in `body` in één transactie.
    func write<T: Sendable>(_ body: @Sendable (Connection) throws -> T) throws -> T {
        try connection.withLock { connection in
            try connection.transaction { try body(connection) }
        }
    }
}
