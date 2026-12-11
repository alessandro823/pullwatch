import Foundation
import Synchronization
import Testing
@testable import PullwatchCore

/// Opslaan na een korte rust, buiten de main thread: één schrijfbeurt per reeks wijzigingen.
@Suite struct DeferredStoreTests {
    let url = FileManager.default.temporaryDirectory
        .appending(path: "deferred-\(UUID().uuidString)").appending(path: "value.json")

    private func stored() throws -> [String]? {
        try JSONFileStore<[String]>(url: url).load()
    }

    @Test func `Two values within the delay write once, the last one`() throws {
        let store = DeferredStore(store: JSONFileStore<[String]>(url: url, compact: true), delay: .seconds(60))

        store.schedule(["a"])
        store.schedule(["b"])
        store.flush()

        #expect(try stored() == ["b"])
        #expect(store.writeCount == 1)
    }

    @Test func `Nothing is written before the delay`() throws {
        let store = DeferredStore(store: JSONFileStore<[String]>(url: url, compact: true), delay: .seconds(60))

        store.schedule(["a"])

        #expect(try stored() == nil)
        store.flush()
    }

    @Test func `After the delay the value is written by itself`() async throws {
        let store = DeferredStore(store: JSONFileStore<[String]>(url: url, compact: true), delay: .milliseconds(10))

        store.schedule(["a"])
        await store.waitUntilWritten()

        #expect(try stored() == ["a"])
        #expect(store.writeCount == 1)
    }

    @Test func `Flush without a change writes nothing`() {
        let store = DeferredStore(store: JSONFileStore<[String]>(url: url, compact: true), delay: .seconds(60))

        store.flush()

        #expect(store.writeCount == 0)
    }

    @Test func `Compact output has no layout and reads back`() throws {
        let compact = JSONFileStore<[String: Int]>(url: url, compact: true)

        try compact.save(["b": 2, "a": 1])

        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(!text.contains("\n"))
        #expect(try JSONFileStore<[String: Int]>(url: url).load() == ["a": 1, "b": 2])
    }

    @Test func `A failed save keeps the value and tries again`() async throws {
        let failing = FailingStore(failures: 1)
        // Een lange wachttijd voor de tweede poging, zodat die niet al gebeurd is op een trage
        // runner; `flush()` doet hem hier meteen.
        let store = DeferredStore(store: failing, delay: .milliseconds(10), retryDelay: .seconds(60))

        store.schedule(["a"])
        await store.waitUntilWritten()
        #expect(failing.saved == nil)
        store.flush()

        #expect(failing.saved == ["a"])
        #expect(store.writeCount == 1)
    }

    @Test func `After a failed save the retry comes by itself`() async throws {
        let failing = FailingStore(failures: 1)
        let store = DeferredStore(store: failing, delay: .milliseconds(10), retryDelay: .milliseconds(10))

        store.schedule(["a"])
        // De eerste poging faalt; de tweede volgt na `retryDelay` zonder dat iemand iets doet.
        for _ in 0..<200 where failing.saved == nil {
            await store.waitUntilWritten()
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(failing.saved == ["a"])
        #expect(store.writeCount == 1)
    }

    @Test func `A newer value wins over the one that failed`() throws {
        let failing = FailingStore(failures: 1)
        let store = DeferredStore(store: failing, delay: .seconds(60), retryDelay: .seconds(60))

        store.schedule(["a"])
        store.flush()
        store.schedule(["b"])
        store.flush()

        #expect(failing.saved == ["b"])
    }
}

/// Een opslag die de eerste `failures` keer faalt, zoals een bezette database.
private final class FailingStore: PersistentStore {
    private let state: Mutex<(failures: Int, saved: [String]?)>

    init(failures: Int) {
        state = Mutex((failures, nil))
    }

    var saved: [String]? { state.withLock { $0.saved } }

    func load() throws -> [String]? { saved }

    func save(_ value: [String]) throws {
        try state.withLock { state in
            if state.failures > 0 {
                state.failures -= 1
                throw CocoaError(.fileWriteUnknown)
            }
            state.saved = value
        }
    }
}
