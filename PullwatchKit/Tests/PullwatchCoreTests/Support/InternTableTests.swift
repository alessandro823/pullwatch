import Foundation
import PullwatchTestSupport
import Testing
@testable import PullwatchCore

/// Gelijke URL's en namen delen hun opslag als de bewaarde stand gedecodeerd wordt.
@Suite struct InternTableTests {
    /// 200 PR's van dezelfde auteur in dezelfde repo, elk met een eigen link.
    let pullRequests = (1...200).map { number in
        PullRequest.fixture(
            repo: "acme-corporation/payments-service", number: number, authorName: "Someone With A Long Name"
        )
    }

    @Test func `Repeated URLs and names are decoded once`() throws {
        let data = try JSONEncoder().encode(pullRequests)
        let table = InternTable()

        let decoded = try InternTable.$current.withValue(table) {
            try JSONDecoder().decode([PullRequest].self, from: data)
        }

        #expect(decoded == pullRequests)
        // Eén link per PR; de repo en de auteursnaam maar één keer.
        #expect(table.counts.urls == 200)
        #expect(table.counts.strings < 210)
    }

    @Test func `Without a table nothing is collected`() throws {
        let data = try JSONEncoder().encode(pullRequests)

        let decoded = try JSONDecoder().decode([PullRequest].self, from: data)

        #expect(decoded == pullRequests)
        #expect(InternTable.current == nil)
    }

    @Test func `Short strings are not collected`() {
        let table = InternTable()

        _ = table.string("main")
        _ = table.string("a-much-longer-branch-name")

        #expect(table.counts.strings == 1)
    }
}
