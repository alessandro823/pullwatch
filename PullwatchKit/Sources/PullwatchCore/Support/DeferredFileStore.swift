public import Foundation
import Synchronization

nonisolated private let logger = Log(category: "store")

/// Bewaart een waarde na een korte rust, buiten de main thread. Meerdere wijzigingen kort na
/// elkaar worden één schrijfbeurt met de laatste waarde; `flush()` schrijft meteen (bij
/// afsluiten). Coderen en schrijven van een bestand van 12 MB kost honderden milliseconden;
/// op de main thread zou elke klik zo lang haperen.
public final class DeferredFileStore<Value: Codable & Sendable>: Sendable {
    public let store: JSONFileStore<Value>
    private let delay: Duration
    /// De waarde die nog weg moet en de wachttaak die hem gaat schrijven.
    private let state = Mutex<Pending>(Pending())
    /// Het aantal schrijfbeurten; ook het slot om het schrijven heen, zodat een oudere waarde
    /// nooit na een nieuwere op schijf komt.
    private let writes = Mutex(0)

    private struct Pending {
        var value: Value?
        var timer: Task<Void, Never>?
    }

    public init(store: JSONFileStore<Value>, delay: Duration = .seconds(1)) {
        self.store = store
        self.delay = delay
    }

    public var url: URL { store.url }

    /// Leest het bestand zoals `JSONFileStore.load()`.
    public func load() throws -> Value? {
        try store.load()
    }

    /// Onthoudt `value` en schrijft hem na de rustperiode, als er niets nieuws meer bij kwam.
    public func schedule(_ value: Value) {
        state.withLock { pending in
            pending.value = value
            guard pending.timer == nil else { return }
            let delay = delay
            pending.timer = Task.detached(priority: .utility) { [self] in
                try? await Task.sleep(for: delay)
                writePending()
            }
        }
    }

    /// Schrijft wat nog weg moet nu, op de huidige thread.
    public func flush() {
        let timer = state.withLock { $0.timer }
        timer?.cancel()
        writePending()
    }

    /// Het aantal schrijfbeurten tot nu toe (tests).
    package var writeCount: Int {
        writes.withLock { $0 }
    }

    /// Wacht tot de lopende wachttaak geschreven heeft (tests).
    package func waitUntilWritten() async {
        let timer = state.withLock { $0.timer }
        await timer?.value
    }

    private func writePending() {
        writes.withLock { count in
            let value = state.withLock { pending -> Value? in
                let value = pending.value
                pending.value = nil
                pending.timer = nil
                return value
            }
            guard let value else { return }
            do {
                try store.save(value)
                count += 1
            } catch {
                logger.error("\(store.url.lastPathComponent) opslaan mislukt: \(error.localizedDescription)")
            }
        }
    }
}
