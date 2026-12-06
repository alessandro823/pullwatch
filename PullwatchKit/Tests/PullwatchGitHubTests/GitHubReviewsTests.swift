import Foundation
import Testing
@testable import PullwatchCore
@testable import PullwatchGitHub
import PullwatchTestSupport

/// De reviews van je eigen PR's via dezelfde GraphQL-vraag als co-auteurs en checks.
@Suite struct GitHubReviewsTests {
    let http = MockHTTPClient()

    var provider: GitHubProvider { makeProvider(http) }

    let mine = PullRequest.fixture(repo: "acme/web", number: 7, authorId: "octocat", authorName: "octocat")

    func body(_ request: URLRequest?) throws -> String {
        try #require(request?.httpBody.flatMap { String(data: $0, encoding: .utf8) })
    }

    func answer(_ pullRequest: String) {
        http.on("api.github.com/graphql", body: #"{"data":{"pr0":{"pullRequest":{\#(pullRequest)}}}}"#)
    }

    func state() async throws -> ReviewState? {
        let details = try await provider.details(of: [mine], coAuthorsOf: [], checksOf: [], reviewsOf: [mine.dedupKey])
        guard case .state(let state)? = details.reviews[mine.dedupKey] else { return nil }
        return state
    }

    /// Geen stand van de reviews waar die er wel had moeten zijn.
    struct Missing: Error {}

    @Test func `Approved and changes requested from the latest reviews`() async throws {
        answer(#"""
        "mergeStateStatus":"BLOCKED","isDraft":false,
        "latestOpinionatedReviews":{"nodes":[
          {"author":{"__typename":"User","login":"Mona"},"state":"APPROVED"},
          {"author":{"__typename":"User","login":"hubot"},"state":"CHANGES_REQUESTED"},
          {"author":{"__typename":"User","login":"lisa"},"state":"COMMENTED"},
          {"author":null,"state":"APPROVED"}
        ]}
        """#)

        let found = try #require(try await state())

        #expect(found.approvedBy == [ReviewPerson(id: "Mona", name: "Mona")])
        #expect(found.changesRequestedBy == [ReviewPerson(id: "hubot", name: "hubot")])
        let query = try body(http.requests.first)
        #expect(query.contains("latestOpinionatedReviews(first: 20)") && query.contains("mergeStateStatus"))
        #expect(!query.contains("authors(first") && !query.contains("statusCheckRollup"))
    }

    @Test(arguments: [
        ("CLEAN", false, true as Bool?), ("HAS_HOOKS", false, true), ("UNSTABLE", false, false), ("BLOCKED", false, false),
        ("BEHIND", false, false), ("DIRTY", false, false), ("UNKNOWN", false, nil), ("CLEAN", true, false),
    ])
    func `Clean is ready, unstable is not, unknown is nil`(_ status: String, _ isDraft: Bool, _ ready: Bool?) async throws {
        answer(#""mergeStateStatus":"\#(status)","isDraft":\#(isDraft)"#)

        #expect(try await state()?.isReady == ready)
    }

    @Test func `Review summary counts as a comment`() async throws {
        answer(#"""
        "mergeStateStatus":"BLOCKED",
        "reviews":{"nodes":[
          {"databaseId":11,"author":{"__typename":"User","login":"mona"},"body":"Looks good, one question","createdAt":"2026-12-01T10:00:00Z"},
          {"databaseId":12,"author":{"__typename":"User","login":"lisa"},"body":"","createdAt":"2026-12-01T11:00:00Z"}
        ]},
        "comments":{"nodes":[
          {"databaseId":21,"author":{"__typename":"User","login":"lisa"},"createdAt":"2026-12-01T09:00:00Z"}
        ]}
        """#)

        let found = try #require(try await state())

        #expect(found.comments.map(\.id) == ["issue-21", "review-11"])
        #expect(found.comments.map(\.author.name) == ["lisa", "mona"])
        #expect(found.comments.first?.createdAt == Date(timeIntervalSince1970: 1_796_115_600))
    }

    @Test func `Bots are marked`() async throws {
        answer(#"""
        "comments":{"nodes":[
          {"databaseId":1,"author":{"__typename":"Bot","login":"dependabot"},"createdAt":"2026-12-01T09:00:00Z"},
          {"databaseId":2,"author":{"__typename":"User","login":"mona"},"createdAt":"2026-12-01T09:01:00Z"}
        ]}
        """#)

        let found = try #require(try await state())

        #expect(found.comments.map(\.author.isBot) == [true, false])
    }

    @Test func `Review comments in threads count`() async throws {
        answer(#"""
        "reviewThreads":{"nodes":[
          {"comments":{"nodes":[
            {"databaseId":31,"author":{"__typename":"User","login":"mona"},"createdAt":"2026-11-30T09:00:00Z","publishedAt":"2026-12-01T09:00:00Z"},
            {"databaseId":32,"author":{"__typename":"User","login":"octocat"},"createdAt":"2026-12-01T09:05:00Z","publishedAt":"2026-12-01T09:05:00Z"}
          ]}},
          {"comments":{"nodes":[
            {"databaseId":33,"author":null,"createdAt":"2026-12-01T09:06:00Z","publishedAt":"2026-12-01T09:06:00Z"}
          ]}}
        ]}
        """#)

        let found = try #require(try await state())

        // De eigen reactie komt mee; de engine laat hem stil. Een verwijderde gebruiker niet.
        #expect(found.comments.map(\.id) == ["thread-31", "thread-32"])
        // Een comment in de code telt vanaf het moment dat de review verstuurd is, niet vanaf het concept.
        #expect(found.comments.first?.createdAt == Date(timeIntervalSince1970: 1_796_115_600))
    }

    @Test func `Only the newest fifty comments are kept`() async throws {
        let nodes = (1...60).map { #"{"databaseId":\#($0),"author":{"__typename":"User","login":"mona"},"createdAt":"2026-12-01T09:\#(String(format: "%02d", $0 - 1)):00Z"}"# }
        answer(#""comments":{"nodes":[\#(nodes.joined(separator: ","))]}"#)

        let found = try #require(try await state())

        #expect(found.comments.count == 50)
        #expect(found.comments.first?.id == "issue-11" && found.comments.last?.id == "issue-60")
    }

    @Test func `Missing merge state falls back without readiness`() async throws {
        http.onSequence("api.github.com/graphql", bodies: [
            #"{"errors":[{"message":"Field 'mergeStateStatus' doesn't exist on type 'PullRequest'","extensions":{"code":"undefinedField"}}]}"#,
            #"{"data":{"pr0":{"pullRequest":{"isDraft":false,"latestOpinionatedReviews":{"nodes":[{"author":{"__typename":"User","login":"mona"},"state":"APPROVED"}]}}}}}"#,
            #"{"data":{"pr0":{"pullRequest":{"isDraft":false}}}}"#,
        ])
        let provider = provider

        let first = try await provider.details(of: [mine], coAuthorsOf: [], checksOf: [], reviewsOf: [mine.dedupKey])
        _ = try await provider.details(of: [mine], coAuthorsOf: [], checksOf: [], reviewsOf: [mine.dedupKey])

        guard case .state(let state)? = first.reviews[mine.dedupKey] else { throw Missing() }
        #expect(state.isReady == nil)
        #expect(state.approvedBy.map(\.id) == ["mona"])
        // Daarna vraagt hij het veld niet meer.
        #expect(http.requests.count == 3)
        #expect(try !body(http.requests[1]).contains("mergeStateStatus"))
        #expect(try !body(http.requests[2]).contains("mergeStateStatus"))
    }

    @Test func `Refused reviews need permission and the rest still comes`() async throws {
        http.on("api.github.com/graphql", body: #"""
        {"data":{"pr0":{"pullRequest":{"headCommit":{"nodes":[{"commit":{"statusCheckRollup":null}}]},"mergeStateStatus":"CLEAN","reviews":null}}},
         "errors":[{"type":"FORBIDDEN","message":"Resource not accessible by integration","path":["pr0","pullRequest","reviews"]}]}
        """#)

        let details = try await provider.details(of: [mine], coAuthorsOf: [], checksOf: [mine.dedupKey], reviewsOf: [mine.dedupKey])

        #expect(details.reviews[mine.dedupKey] == .needsPermission)
        #expect(details.checks[mine.dedupKey] == .counts(CheckCounts()))
    }

    @Test func `Checks and reviews share one request, and a missing pull request gives nothing`() async throws {
        let gone = PullRequest.fixture(repo: "acme/gone", number: 1, authorId: "octocat", authorName: "octocat")
        http.on("api.github.com/graphql", body: #"""
        {"data":{"pr0":{"pullRequest":{"headCommit":{"nodes":[{"commit":{"statusCheckRollup":null}}]},"mergeStateStatus":"CLEAN","isDraft":false}},
                 "pr1":{"pullRequest":null}}}
        """#)

        let details = try await provider.details(
            of: [mine, gone], coAuthorsOf: [], checksOf: [mine.dedupKey], reviewsOf: [mine.dedupKey, gone.dedupKey]
        )

        #expect(http.requests.count == 1)
        #expect(details.reviews[mine.dedupKey] == .state(ReviewState(isReady: true)))
        #expect(details.reviews[gone.dedupKey] == nil)
        let query = try body(http.requests.first)
        #expect(query.contains("reviewThreads(last: 20)") && query.contains("comments(last: 50)"))
    }

    @Test func `Refused merge state keeps the rest of the reviews`() async throws {
        http.onSequence("api.github.com/graphql", bodies: [
            #"{"data":{"pr0":{"pullRequest":null}},"errors":[{"type":"FORBIDDEN","message":"Resource not accessible by integration","path":["pr0","pullRequest","mergeStateStatus"]}]}"#,
            #"{"data":{"pr0":{"pullRequest":{"commits":{"nodes":[]},"isDraft":false,"latestOpinionatedReviews":{"nodes":[{"author":{"__typename":"User","login":"mona"},"state":"APPROVED"}]}}}}}"#,
        ])

        let details = try await provider.details(of: [mine], coAuthorsOf: [mine.dedupKey], checksOf: [], reviewsOf: [mine.dedupKey])

        guard case .state(let state)? = details.reviews[mine.dedupKey] else { throw Missing() }
        #expect(state.approvedBy.map(\.id) == ["mona"])
        #expect(state.isReady == nil)
        #expect(details.coAuthors[mine.dedupKey] == [])
        #expect(http.requests.count == 2)
        #expect(try !body(http.requests[1]).contains("mergeStateStatus"))
    }

    @Test func `An unknown review field turns off the reviews, not the checks`() async throws {
        http.onSequence("api.github.com/graphql", bodies: [
            #"{"errors":[{"message":"Field 'latestOpinionatedReviews' doesn't exist on type 'PullRequest'","extensions":{"code":"undefinedField"}}]}"#,
            #"{"data":{"pr0":{"pullRequest":{"headCommit":{"nodes":[{"commit":{"statusCheckRollup":null}}]}}}}}"#,
        ])
        let provider = provider

        let details = try await provider.details(of: [mine], coAuthorsOf: [], checksOf: [mine.dedupKey], reviewsOf: [mine.dedupKey])
        _ = try await provider.details(of: [mine], coAuthorsOf: [], checksOf: [mine.dedupKey], reviewsOf: [mine.dedupKey])

        #expect(details.checks[mine.dedupKey] == .counts(CheckCounts()))
        #expect(details.reviews[mine.dedupKey] == nil)
        #expect(http.requests.count == 3)
        #expect(try body(http.requests[1]).contains("statusCheckRollup"))
        #expect(try !body(http.requests[1]).contains("latestOpinionatedReviews"))
        #expect(try !body(http.requests[2]).contains("latestOpinionatedReviews"))
    }

    @Test func `GitHub supports reviews`() {
        #expect(ProviderKind.gitHub.supportsReviews)
    }
}
