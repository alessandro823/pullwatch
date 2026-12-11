/// Een plek waar één waarde bewaard wordt: `config.json` (`JSONFileStore`), of de tabellen van
/// de database (`PullwatchStore`). Modellen en de poll-engine kennen alleen dit protocol, zodat
/// ze niet weten waar hun stand staat en de tests een bestand of het geheugen kunnen geven.
public protocol PersistentStore<Value>: Sendable {
    associatedtype Value: Sendable

    /// `nil`: er is nog nooit iets bewaard.
    func load() throws -> Value?

    func save(_ value: Value) throws
}
