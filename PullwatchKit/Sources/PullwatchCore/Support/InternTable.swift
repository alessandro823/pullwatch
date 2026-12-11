public import Foundation
import Synchronization

/// Deelt gelijke waarden tijdens het decoderen van de bewaarde stand. Duizenden PR's en pushes
/// hebben dezelfde avatar-URL, repo- en auteursnaam; zonder deze tabel krijgt elke rij een eigen
/// kopie (een `URL` kost ruim 300 bytes). Gezet met `InternTable.$current.withValue(_:)` rond
/// een decodeerbeurt (`PullwatchStore`); zonder tabel decodeert alles zoals altijd.
package final class InternTable: Sendable {
    @TaskLocal package static var current: InternTable?

    /// Kortere tekst staat al in de waarde zelf (Swift's kleine strings) en kost niets extra.
    static let minimumStringBytes = 16

    private let values = Mutex(Values())

    private struct Values {
        var strings: [String: String] = [:]
        var urls: [String: URL] = [:]
    }

    package init() {}

    func string(_ string: String) -> String {
        guard string.utf8.count >= Self.minimumStringBytes else { return string }
        return values.withLock { values in
            if let shared = values.strings[string] { return shared }
            values.strings[string] = string
            return string
        }
    }

    func url(_ url: URL) -> URL {
        let key = url.absoluteString
        return values.withLock { values in
            if let shared = values.urls[key] { return shared }
            values.urls[key] = url
            return url
        }
    }

    /// Het aantal verschillende waarden (tests).
    package var counts: (strings: Int, urls: Int) {
        values.withLock { ($0.strings.count, $0.urls.count) }
    }
}

// Concrete overloads gaan voor de generieke `decode(_:forKey:)`: de gesynthetiseerde en de
// handgeschreven `init(from:)` van elk type in PullwatchCore komen hier langs, zonder dat die
// typen iets hoeven te weten. Bewust `internal`: alleen de typen van deze module.
extension KeyedDecodingContainer {
    func decode(_ type: URL.Type, forKey key: Key) throws -> URL {
        let url = try decodeGeneric(type, forKey: key)
        return InternTable.current?.url(url) ?? url
    }

    func decodeIfPresent(_ type: URL.Type, forKey key: Key) throws -> URL? {
        guard let url = try decodeGenericIfPresent(type, forKey: key) else { return nil }
        return InternTable.current?.url(url) ?? url
    }

    func decode(_ type: String.Type, forKey key: Key) throws -> String {
        let string = try decodeGeneric(type, forKey: key)
        return InternTable.current?.string(string) ?? string
    }

    func decodeIfPresent(_ type: String.Type, forKey key: Key) throws -> String? {
        guard let string = try decodeGenericIfPresent(type, forKey: key) else { return nil }
        return InternTable.current?.string(string) ?? string
    }

    /// In een generieke context kiest Swift de eis van het protocol, niet de overloads hierboven.
    private func decodeGeneric<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T {
        try decode(type, forKey: key)
    }

    private func decodeGenericIfPresent<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T? {
        try decodeIfPresent(type, forKey: key)
    }
}
