import Foundation
import Synchronization

/// Laat gelijke strings en URL's één opslag delen terwijl een bestand laadt of een versiecheck
/// loopt. De bewaarde stand herhaalt veel: dezelfde repo, auteur en profielfoto bij duizenden PR's
/// en pushes, hetzelfde register, bereik en "via" bij tienduizenden installs. Elke kopie is
/// anders een eigen stuk geheugen. De tabel leeft alleen in `shared(_:)`; daarna delen de waarden
/// hun opslag nog, maar groeit er niets meer bij.
package final class Interner: Sendable {
    @TaskLocal static var current: Interner?

    private let strings = Mutex<Set<String>>([])
    private let urls = Mutex<Set<URL>>([])

    init() {}

    /// Voert `body` uit met een tabel; binnen een lopende tabel geldt die.
    package static func shared<T>(_ body: () throws -> T) rethrows -> T {
        if current != nil { return try body() }
        return try $current.withValue(Interner(), operation: body)
    }

    package static func shared<T>(_ body: nonisolated(nonsending) () async throws -> T) async rethrows -> T {
        if current != nil { return try await body() }
        return try await $current.withValue(Interner(), operation: body)
    }

    func string(_ value: String) -> String {
        // Tot 15 bytes staat een string in de waarde zelf: delen levert niets op.
        guard value.utf8.count > 15 else { return value }
        return strings.withLock { $0.insert(value).memberAfterInsert }
    }

    func url(_ value: URL) -> URL {
        urls.withLock { $0.insert(value).memberAfterInsert }
    }
}

extension String {
    /// Deze string, of een gelijke die al in de tabel van `Interner.shared(_:)` staat.
    var interned: String { Interner.current?.string(self) ?? self }
}

extension Optional<String> {
    var interned: String? { map(\.interned) }
}

extension Array<String> {
    var interned: [String] {
        guard let interner = Interner.current else { return self }
        return map(interner.string)
    }
}

extension Dictionary<String, String> {
    var interned: [String: String] {
        guard let interner = Interner.current else { return self }
        return Dictionary(uniqueKeysWithValues: map { (interner.string($0.key), interner.string($0.value)) })
    }
}

extension Dictionary where Key == String {
    /// Met gedeelde sleutels: de PR-sleutels van de seen state staan in meerdere tabellen.
    var internedKeys: [String: Value] {
        guard let interner = Interner.current else { return self }
        return Dictionary(uniqueKeysWithValues: map { (interner.string($0.key), $0.value) })
    }
}

extension Optional<[String: String]> {
    var interned: [String: String]? { map(\.interned) }
}

extension URL {
    /// Deze URL, of een gelijke die al in de tabel van `Interner.shared(_:)` staat.
    var interned: URL { Interner.current?.url(self) ?? self }
}

extension Optional<URL> {
    var interned: URL? { map(\.interned) }
}
