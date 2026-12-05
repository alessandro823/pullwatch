import Foundation
import PullwatchCore
import Testing

@testable import Pullwatch

/// Het zoeken van PR's en Tags, los van de view: zo kan het buiten de main thread draaien.
@Suite struct HistorySearchTests {
    let account: UUID
    let history: History

    init() {
        let account = UUID()
        func pr(_ number: Int, _ title: String, author: String, repo: String = "o/r", age: TimeInterval) -> PullRequest {
            PullRequest(
                accountId: account, repo: repo, number: number, title: title, authorId: author, authorName: author,
                isDraft: false, createdAt: Date(timeIntervalSince1970: 1_800_000_000 - age),
                webURL: URL(string: "https://example.com/\(number)")!
            )
        }
        var history = History()
        history.add(pullRequests: [
            pr(1, "Fix login", author: "Mona", age: 300),
            pr(2, "Add charts", author: "Lisa", repo: "o/charts", age: 200),
            pr(3, "Fix charts crash", author: "Monique", repo: "o/charts", age: 100),
        ], tags: [], at: Date(timeIntervalSince1970: 1_800_000_000))
        self.account = account
        self.history = history
    }

    private func search(
        _ text: String, authors: Set<String> = [], repos: [HistoryRepo] = [],
        sortOrder: [KeyPathComparator<HistoryItem>] = [KeyPathComparator(\HistoryItem.entry.title)]
    ) -> HistorySearch.Result {
        HistorySearch(
            text: text, kind: .pullRequest, group: nil, authors: authors, repos: repos, tagFilter: .all,
            sortOrder: sortOrder, providerKinds: [:]
        ).run(in: history)
    }

    @Test func `Text finds titles without regard to case`() {
        #expect(search("fix").rows.map(\.entry.title) == ["Fix charts crash", "Fix login"])
    }

    @Test func `Empty text gives everything in the sort order`() {
        #expect(search("  ").rows.map(\.entry.title) == ["Add charts", "Fix charts crash", "Fix login"])
    }

    @Test func `An author token keeps only that author`() {
        #expect(search("", authors: ["Lisa"]).rows.map(\.entry.title) == ["Add charts"])
    }

    @Test func `A repo token keeps only that repository`() {
        let repo = HistoryRepo(accountId: account, repo: "O/Charts")
        #expect(search("", repos: [repo]).rows.map(\.entry.title) == ["Add charts", "Fix charts crash"])
    }

    @Test func `Text suggests matching authors that are no token yet`() {
        #expect(search("mon").suggestedAuthors == ["Mona", "Monique"])
        #expect(search("mon", authors: ["Mona"]).suggestedAuthors == ["Monique"])
        #expect(search("").suggestedAuthors.isEmpty)
    }

    @Test func `The background search gives the same result`() async {
        let query = HistorySearch(
            text: "charts", kind: .pullRequest, group: nil, authors: [], repos: [], tagFilter: .all,
            sortOrder: [KeyPathComparator(\HistoryItem.entry.title)], providerKinds: [:]
        )
        let result = await query.runInBackground(in: history)
        #expect(result == query.run(in: history))
    }
}
