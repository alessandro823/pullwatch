import Foundation
import Synchronization

/// Laat gelijke strings en URL's één opslag delen terwijl een bestand laadt of een versiecheck
/// loopt. De bewaarde stand herhaalt veel: dezelfde repo, auteur en profielfoto bij duizenden PR's
/// en pushes, hetzelfde register, bereik en "via" bij tienduizenden installs. Elke kopie is
/// anders een eigen stuk geheugen. De tabel leeft alleen in `shared(_:)`; daarna delen de waarden
/// hun opslag nog, maar groeit er niets meer bij. Elke `String` en `URL` die een type van deze
/// module decodeert, gaat er vanzelf langs (de overloads onderaan); `.interned` doet het voor
/// wat de versiecheck zelf maakt en voor lijsten en sleutels.
package final class Interner: Sendable {
    @TaskLocal package static var current: Interner?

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

    /// Het aantal verschillende waarden (tests).
    package var counts: (strings: Int, urls: Int) {
        (strings.withLock(\.count), urls.withLock(\.count))
    }
}

// Concrete overloads gaan voor de generieke `decode(_:forKey:)`: de gesynthetiseerde en de
// handgeschreven `init(from:)` van elk type in PullwatchCore komen hier langs, zonder dat die
// typen iets hoeven te weten. Bewust `internal`: alleen de typen van deze module.
extension KeyedDecodingContainer {
    func decode(_ type: URL.Type, forKey key: Key) throws -> URL {
        try decodeGeneric(type, forKey: key).interned
    }

    func decodeIfPresent(_ type: URL.Type, forKey key: Key) throws -> URL? {
        try decodeGenericIfPresent(type, forKey: key).interned
    }

    func decode(_ type: String.Type, forKey key: Key) throws -> String {
        try decodeGeneric(type, forKey: key).interned
    }

    func decodeIfPresent(_ type: String.Type, forKey key: Key) throws -> String? {
        try decodeGenericIfPresent(type, forKey: key).interned
    }

    /// In een generieke context kiest Swift de eis van het protocol, niet de overloads hierboven.
    private func decodeGeneric<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T {
        try decode(type, forKey: key)
    }

    private func decodeGenericIfPresent<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T? {
        try decodeIfPresent(type, forKey: key)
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
