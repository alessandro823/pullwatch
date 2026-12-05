import Foundation
import Testing
@testable import PullwatchCore

/// Opslaan na een korte rust, buiten de main thread: één schrijfbeurt per reeks wijzigingen.
@Suite struct DeferredFileStoreTests {
    let url = FileManager.default.temporaryDirectory
        .appending(path: "deferred-\(UUID().uuidString)").appending(path: "value.json")

    private func stored() throws -> [String]? {
        try JSONFileStore<[String]>(url: url).load()
    }

    @Test func `Two values within the delay write once, the last one`() throws {
        let store = DeferredFileStore(store: JSONFileStore<[String]>(url: url, compact: true), delay: .seconds(60))

        store.schedule(["a"])
        store.schedule(["b"])
        store.flush()

        #expect(try stored() == ["b"])
        #expect(store.writeCount == 1)
    }

    @Test func `Nothing is written before the delay`() throws {
        let store = DeferredFileStore(store: JSONFileStore<[String]>(url: url, compact: true), delay: .seconds(60))

        store.schedule(["a"])

        #expect(try stored() == nil)
        store.flush()
    }

    @Test func `After the delay the value is written by itself`() async throws {
        let store = DeferredFileStore(store: JSONFileStore<[String]>(url: url, compact: true), delay: .milliseconds(10))

        store.schedule(["a"])
        await store.waitUntilWritten()

        #expect(try stored() == ["a"])
        #expect(store.writeCount == 1)
    }

    @Test func `Flush without a change writes nothing`() {
        let store = DeferredFileStore(store: JSONFileStore<[String]>(url: url, compact: true), delay: .seconds(60))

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
}
