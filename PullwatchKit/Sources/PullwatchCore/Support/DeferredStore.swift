import Foundation
import Synchronization

nonisolated private let logger = Log(category: "store")

/// Bewaart een waarde na een korte rust, buiten de main thread. Meerdere wijzigingen kort na
/// elkaar worden één schrijfbeurt met de laatste waarde; `flush()` schrijft meteen (bij
/// afsluiten). Ook met de database, die alleen veranderde rijen schrijft, blijft het vergelijken
/// van duizenden items werk dat niet op de main thread hoort.
public final class DeferredStore<Value: Sendable>: Sendable {
    public let store: any PersistentStore<Value>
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

    /// Na een mislukte schrijfbeurt (database bezet, schijf vol) wacht de volgende poging
    /// zo lang, zodat een blijvende fout het log niet elke seconde vult.
    private let retryDelay: Duration

    public init(store: any PersistentStore<Value>, delay: Duration = .seconds(1), retryDelay: Duration = .seconds(5)) {
        self.store = store
        self.delay = delay
        self.retryDelay = retryDelay
    }

    /// Leest zoals `PersistentStore.load()`.
    public func load() throws -> Value? {
        try store.load()
    }

    /// Onthoudt `value` en schrijft hem na de rustperiode, als er niets nieuws meer bij kwam.
    public func schedule(_ value: Value) {
        state.withLock { pending in
            pending.value = value
            arm(&pending, after: delay)
        }
    }

    /// Start de wachttaak als er nog geen loopt.
    private func arm(_ pending: inout Pending, after delay: Duration) {
        guard pending.timer == nil else { return }
        pending.timer = Task.detached(priority: .utility) { [self] in
            try? await Task.sleep(for: delay)
            writePending()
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
                logger.error("\(Value.self) opslaan mislukt, later opnieuw: \(error.localizedDescription)")
                // Terugzetten, tenzij er intussen iets nieuwers kwam: dat gaat dan in zijn plaats.
                state.withLock { pending in
                    if pending.value == nil { pending.value = value }
                    arm(&pending, after: retryDelay)
                }
            }
        }
    }
}
