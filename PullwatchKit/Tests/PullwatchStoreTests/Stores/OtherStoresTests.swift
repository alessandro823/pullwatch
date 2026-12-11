import Foundation
import PullwatchCore
import PullwatchTestSupport
import Testing
@testable import PullwatchStore

/// De branch-log, het versierapport en de versiegeschiedenis.
@Suite struct OtherStoresTests {
    let stores: DataStores

    init() throws {
        stores = try DataStores.inMemory()
    }

    static func report(checkedAt: Date = .testStart, repos: [String] = ["acme/a", "acme/b"]) -> VersionReport {
        VersionReport(
            checkedAt: checkedAt,
            repos: repos.map { RepoVersions(accountId: fixedAccountId, repo: $0, components: []) },
            advisoryMisses: ["GHSA-1": checkedAt], format: VersionReport.currentFormat
        )
    }

    @Test func `The branch log reads back in its order`() throws {
        var log = BranchLog()
        log.add([.fixture(newSha: "a", pushedAt: .testStart), .fixture(newSha: "b", pushedAt: .testStart + 10)])
        try stores.branches.save(log)

        #expect(try BranchLogStore(database: stores.database).load() == log)
    }

    @Test func `The version report reads back`() throws {
        let report = Self.report()
        try stores.versions.save(report)

        #expect(try VersionReportStore(database: stores.database).load() == report)
    }

    @Test func `Checking one repo again writes that repo`() throws {
        let report = Self.report(repos: (0..<100).map { "acme/r\($0)" })
        try stores.versions.save(report)
        let before = try stores.database.totalChanges

        // Een andere uitkomst die de repo op zijn plek laat (een fout zou hem verplaatsen).
        let fresh = RepoVersions(accountId: fixedAccountId, repo: "acme/r7", components: [], skippedSources: [.osv])
        let updated = report.replacing(fresh, latest: [:], metadata: [:])
        try stores.versions.save(updated)

        #expect(try stores.database.totalChanges - before == 2)
        #expect(try VersionReportStore(database: stores.database).load() == updated)
    }

    @Test func `The version history keeps its snapshots oldest first`() throws {
        var history = VersionHistory()
        history.append(Self.report(checkedAt: .testStart))
        history.append(Self.report(checkedAt: .testStart + 86_400))
        try stores.versionHistory.save(history)

        let loaded = try #require(try VersionHistoryStore(database: stores.database).load())

        #expect(loaded == history)
        #expect(loaded.snapshots.map(\.checkedAt) == [.testStart, .testStart + 86_400])
    }
}
