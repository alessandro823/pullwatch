import Foundation
@testable import PullwatchCore
import PullwatchTestSupport
import Testing
@testable import PullwatchStore

@Suite struct SeenStateStoreTests {
    let database: Database
    let store: SeenStateStore

    init() throws {
        database = try Database.inMemory()
        store = SeenStateStore(database: database)
    }

    /// Elk woordenboek van `SeenState` met minstens één waarde.
    static func fullState() -> SeenState {
        let at = Date.testStart
        let account = Account.fixture(repoWatch: ["p/r": .none])
        var state = SeenState()
        state.seen = ["a:1": at, "a:2": at + 1]
        state.lastSettings = [account.id.uuidString: account.filterSettings]
        state.tagSeeded = ["a:p/r": at]
        state.syncMarks = [account.id.uuidString: SyncMark(at: at, settings: account.filterSettings, retention: .sixMonths)]
        state.coAuthors = ["a:1": CoAuthorMark(revision: "r1", people: [Person(name: "Ada")], at: at)]
        state.tagFingerprints = ["a:p/r": "v1|v1"]
        state.checks = ["a:1": CheckMark(revision: "r1", checks: .counts(CheckCounts(passed: 2, failed: 1)), fetchedAt: at, at: at)]
        state.reviews = ["a:1": ReviewMark(commentIds: ["c"], approvedBy: ["bob"], changesRequestedBy: [], isReady: true, at: at)]
        state.queued = ["a:1": QueueMark(kind: .mergeQueue, at: at)]
        state.branchHeads = ["a:p/r": BranchHeads(heads: ["main": "abc"], fingerprint: "f", seenAt: at)]
        state.repoBranches = ["a:p/r": RepoBranches(accountId: fixedAccountId, repo: "p/r", defaultBranch: "main", checkedAt: at)]
        return state
    }

    @Test func `Nothing saved yet reads as nil`() throws {
        #expect(try store.load() == nil)
    }

    @Test func `Every part of the state reads back`() throws {
        let state = Self.fullState()
        try store.save(state)

        #expect(try SeenStateStore(database: database).load() == state)
    }

    @Test func `One poll that marks one key writes one row`() throws {
        var state = Self.fullState()
        for number in 0..<500 { state.seen["b:\(number)"] = .testStart }
        try store.save(state)
        let before = try database.totalChanges

        state.seen["new"] = .testStart + 60
        try store.save(state)

        #expect(try database.totalChanges - before == 2)
    }

    @Test func `Pruned entries leave their tables`() throws {
        var state = Self.fullState()
        try store.save(state)

        state.prune(now: .testStart + 31 * 86_400)
        try store.save(state)

        #expect(try SeenStateStore(database: database).load() == state)
        #expect(try database.count("seen_key") == 0)
        #expect(try database.count("pr_checks") == 0)
    }
}
