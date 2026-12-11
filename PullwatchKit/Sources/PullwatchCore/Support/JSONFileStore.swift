public import Foundation

/// Eén waarde als JSON-bestand. Voor `config.json`, dat klein is, met de hand te lezen en ook
/// door de helper `pullwatch-mcp` gelezen wordt; de grote stand staat in de database.
public struct JSONFileStore<Value: Codable & Sendable>: PersistentStore {
    public let url: URL
    /// Zonder opmaak en volgorde: veel sneller te schrijven, en even goed te lezen. Voor de grote
    /// bestanden die niemand met de hand bewerkt; config.json blijft opgemaakt.
    public let compact: Bool

    public init(url: URL, compact: Bool = false) {
        self.url = url
        self.compact = compact
    }

    /// Geeft `nil` als het bestand niet bestaat.
    public func load() throws -> Value? {
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return nil }
        let data = try Data(contentsOf: url)
        return try Interner.shared { try JSONDecoder().decode(Value.self, from: data) }
    }

    public func save(_ value: Value) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = compact ? [] : [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: url, options: .atomic)
    }
}

public enum AppPaths {
    /// Launch-argument (`-PullwatchDataDirectory <map>`) waarmee de app met een eigen, lege
    /// datamap start: voor UI-tests, zodat die nooit de echte config en geschiedenis gebruiken.
    static let directoryOverrideKey = "PullwatchDataDirectory"

    public static func file(_ name: String, defaults: UserDefaults = .standard) -> URL {
        directory(defaults: defaults).appending(path: name)
    }

    public static func directory(defaults: UserDefaults = .standard) -> URL {
        if let override = defaults.string(forKey: directoryOverrideKey), !override.isEmpty {
            return URL(filePath: override, directoryHint: .isDirectory)
        }
        return URL.applicationSupportDirectory.appending(path: "Pullwatch")
    }
}
