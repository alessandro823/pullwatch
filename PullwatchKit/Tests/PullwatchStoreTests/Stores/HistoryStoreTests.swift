import Foundation
import PullwatchCore
import PullwatchTestSupport
import Testing
@testable import PullwatchStore

@Suite struct HistoryStoreTests {
    let database: Database
    let store: HistoryStore

    init() throws {
        database = try Database.inMemory()
        store = HistoryStore(database: database)
    }

    @Test func `Nothing saved yet reads as nil`() throws {
        #expect(try store.load() == nil)
    }

    @Test func `An empty history reads back as empty, not as nil`() throws {
        try store.save(History())

        #expect(try HistoryStore(database: database).load() == History())
    }

    @Test func `The history reads back the same, in its order`() throws {
        var history = History.fixture(count: 5)
        history.merge(syncedTags: [.fixture(name: "v2", createdAt: .testStart + 2.5)])
        history.markRead(history.items[1].id)
        try store.save(history)

        let loaded = try #require(try HistoryStore(database: database).load())

        #expect(loaded == history)
        #expect(loaded.items.map(\.id) == history.items.map(\.id))
    }

    @Test func `More rows than one chunk read back the same, in their order`() throws {
        let history = History.fixture(count: 2 * TableMirror<HistoryItem>.chunkSize + 7)
        try store.save(history)

        let loaded = try #require(try HistoryStore(database: database).load())

        #expect(loaded.items.map(\.id) == history.items.map(\.id))
        #expect(loaded == history)
    }

    @Test func `An unreadable row in a later chunk skips only that row`() throws {
        let history = History.fixture(count: TableMirror<HistoryItem>.chunkSize + 10)
        try store.save(history)
        let broken = history.items[TableMirror<HistoryItem>.chunkSize + 3].id
        try database.write { try $0.run("UPDATE history_item SET item = '{}' WHERE id = ?", [.text(broken)]) }

        let loaded = try #require(try HistoryStore(database: database).load())

        #expect(loaded.items.map(\.id) == history.items.map(\.id).filter { $0 != broken })
    }

    @Test func `Marking one item read writes one row`() throws {
        var history = History.fixture(count: 200)
        try store.save(history)
        let before = try database.totalChanges

        history.markRead(history.items[50].id)
        try store.save(history)

        // De rij zelf en de datum in `saved_value`.
        #expect(try database.totalChanges - before == 2)
        #expect(try HistoryStore(database: database).load() == history)
    }

    @Test func `A new item on top writes only that item`() throws {
        var history = History.fixture(count: 200)
        try store.save(history)
        let before = try database.totalChanges

        history.add(pullRequests: [.fixture(number: 999)], tags: [], at: .testStart + 1_000)
        try store.save(history)

        #expect(try database.totalChanges - before == 2)
        #expect(try HistoryStore(database: database).load()?.items.first?.id == history.items.first?.id)
    }

    @Test func `Saving the same history again writes no item`() throws {
        let history = History.fixture(count: 50)
        try store.save(history)
        let before = try database.totalChanges

        try store.save(history)

        #expect(try database.totalChanges - before == 1)
    }

    @Test func `Removed items leave the table`() throws {
        var history = History.fixture(count: 10)
        try store.save(history)

        _ = history.prune(now: .testStart + 5 + 61 * 86_400, retention: .twoMonths)
        try store.save(history)

        #expect(try database.count("history_item") == history.items.count)
        #expect(try HistoryStore(database: database).load() == history)
    }

    /// Een nieuwere Pullwatch kan rijen schrijven die deze niet leest (na een downgrade): die
    /// worden overgeslagen, maar niet weggegooid.
    @Test func `A row that cannot be read is skipped and kept`() throws {
        let history = History.fixture(count: 3)
        try store.save(history)
        try database.write { try $0.run("UPDATE history_item SET item = '{\"kapot\":1}' WHERE id = ?1", [.text(history.items[0].id)]) }

        let fresh = HistoryStore(database: database)
        var loaded = try #require(try fresh.load())
        loaded.add(pullRequests: [.fixture(number: 99)], tags: [], at: .testStart + 100)
        try fresh.save(loaded)
        try fresh.save(loaded)

        #expect(loaded.items.map(\.id).contains(history.items[1].id))
        #expect(!loaded.items.map(\.id).contains(history.items[0].id))
        #expect(try database.count("history_item") == 4)
    }

    @Test func `Pruning old items from the end writes only the deletes`() throws {
        var history = History.fixture(count: 200)
        try store.save(history)
        let before = try database.totalChanges

        // Pull requests 1 tot en met 50 zijn ouder dan twee maanden.
        _ = history.prune(now: .testStart + 50.5 + 61 * 86_400, retention: .twoMonths)
        try store.save(history)

        // 50 rijen weg, en de datum in `saved_value`; geen enkele positie verschuift.
        #expect(history.items.count == 150)
        #expect(try database.totalChanges - before == 51)
        #expect(try HistoryStore(database: database).load() == history)
    }

    @Test func `An item that moves keeps the order right`() throws {
        var history = History.fixture(count: 20)
        try store.save(history)

        // Een sync met een oudere PR: de geschiedenis sorteert hem tussen de andere in.
        history.merge(synced: [.fixture(number: 500, createdAt: .testStart + 10.5)])
        try store.save(history)

        #expect(try HistoryStore(database: database).load()?.items.map(\.id) == history.items.map(\.id))
    }

    @Test func `Columns hold what SQL needs without reading the JSON`() throws {
        var history = History.fixture(count: 3)
        history.markRead(history.items[0].id)
        try store.save(history)

        let unread = try database.read { Int(try $0.scalar("SELECT count(*) FROM history_item WHERE is_read = 0") ?? 0) }
        #expect(unread == history.unreadCount)
    }
}
