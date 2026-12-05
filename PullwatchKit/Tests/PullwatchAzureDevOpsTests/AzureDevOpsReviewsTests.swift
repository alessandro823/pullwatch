import Foundation
import Testing
@testable import PullwatchAzureDevOps
@testable import PullwatchCore
import PullwatchTestSupport

@Suite struct AzureDevOpsReviewsTests {
    let http = MockHTTPClient()
    let projects = #"{"count":1,"value":[{"name":"My Project"}]}"#
    let build = "0609b952-1397-4640-95ec-e00a01b2c241"

    func pullRequests(reviewers: String = "[]", mergeStatus: String? = "succeeded", draft: Bool = false) -> String {
        let merge = mergeStatus.map { #","mergeStatus":"\#($0)""# } ?? ""
        return #"""
        {"value":[{"pullRequestId":17,"title":"PR 17","creationDate":"2025-10-15T10:00:00Z","isDraft":\#(draft),
         "createdBy":{"id":"user-guid","displayName":"Jan Jansen"},
         "repository":{"name":"api","project":{"name":"My Project","id":"project-guid"}},
         "reviewers":\#(reviewers)\#(merge)}]}
        """#
    }

    func evaluations(_ items: [(status: String, blocking: Bool)]) -> String {
        let list = items.map {
            #"{"status":"\#($0.status)","configuration":{"isEnabled":true,"isBlocking":\#($0.blocking),"type":{"id":"\#(build)"}}}"#
        }
        return #"{"value":[\#(list.joined(separator: ","))]}"#
    }

    let emptyThreads = #"{"value":[]}"#

    func review(
        reviewers: String = "[]", mergeStatus: String? = "succeeded", draft: Bool = false,
        evaluations: String? = nil, threads: String? = nil, threadsStatus: Int = 200
    ) async throws -> PRReviews? {
        http.on("_apis/projects", body: projects)
        http.on("_apis/git/pullrequests?", body: pullRequests(reviewers: reviewers, mergeStatus: mergeStatus, draft: draft))
        http.on("pullRequests/17/threads", status: threadsStatus, body: threads ?? emptyThreads)
        if let evaluations { http.on("_apis/policy/evaluations", body: evaluations) }
        else { http.on("_apis/policy/evaluations", status: 403, body: "") }
        let provider = makeProvider(http)
        let pr = try #require(try await provider.openPullRequests().first)
        let result = try await provider.reviews(of: [pr])
        expectCalledHostsAreListed(
            called: Set(http.requests.compactMap { $0.url?.host() }), expected: ["dev.azure.com"], listed: ["dev.azure.com"]
        )
        return result[pr.dedupKey]
    }

    @Test func `Votes become approved and changes requested`() async throws {
        let reviewers = #"""
        [{"id":"a","displayName":"Ann","uniqueName":"ann@x.nl","vote":10},
         {"id":"b","displayName":"Bob","uniqueName":"bob@x.nl","vote":5},
         {"id":"c","displayName":"Cas","uniqueName":"cas@x.nl","vote":-10},
         {"id":"d","displayName":"Dee","uniqueName":"dee@x.nl","vote":-5},
         {"id":"e","displayName":"Eve","uniqueName":"eve@x.nl","vote":0}]
        """#
        let state = try #require(try await review(reviewers: reviewers)?.reviewState)
        #expect(state.approvedBy.map(\.id) == ["a", "b"])
        #expect(state.changesRequestedBy.map(\.id) == ["c", "d"])
    }

    @Test func `Group reviewers do not count`() async throws {
        let reviewers = #"[{"id":"g","displayName":"[x]\\Team","vote":10,"isContainer":true}]"#
        let state = try #require(try await review(reviewers: reviewers)?.reviewState)
        #expect(state.approvedBy.isEmpty)
    }

    @Test func `Ready when every blocking policy is approved and the merge succeeds`() async throws {
        let state = try #require(try await review(evaluations: evaluations([("approved", true), ("notApplicable", true)]))?.reviewState)
        #expect(state.isReady == true)
    }

    @Test func `Not ready while a build runs`() async throws {
        let state = try #require(try await review(evaluations: evaluations([("approved", true), ("running", true)]))?.reviewState)
        #expect(state.isReady == false)
    }

    @Test func `Queued merge status is unknown`() async throws {
        let state = try #require(try await review(mergeStatus: "queued", evaluations: evaluations([("approved", true)]))?.reviewState)
        #expect(state.isReady == nil)
        let missing = try #require(try await AzureDevOpsReviewsTests().review(mergeStatus: nil, evaluations: evaluations([("approved", true)]))?.reviewState)
        #expect(missing.isReady == nil)
    }

    @Test func `Non-blocking policy does not block`() async throws {
        let state = try #require(try await review(evaluations: evaluations([("approved", true), ("rejected", false)]))?.reviewState)
        #expect(state.isReady == true)
    }

    @Test func `Unreadable policies or a conflict or a draft`() async throws {
        #expect(try await review()?.reviewState?.isReady == nil)
        #expect(try await AzureDevOpsReviewsTests().review(mergeStatus: "conflicts", evaluations: evaluations([]))?.reviewState?.isReady == false)
        #expect(try await AzureDevOpsReviewsTests().review(draft: true, evaluations: evaluations([]))?.reviewState?.isReady == false)
    }

    @Test func `Required reviewer without approval is not ready`() async throws {
        let reviewers = #"""
        [{"id":"a","displayName":"Ann","uniqueName":"ann@x.nl","vote":10},
         {"id":"b","displayName":"Bob","uniqueName":"bob@x.nl","vote":0,"isRequired":true}]
        """#
        let state = try #require(try await review(reviewers: reviewers, evaluations: evaluations([("approved", true)]))?.reviewState)
        #expect(state.isReady == false)
    }

    @Test func `Required group without approval is not ready`() async throws {
        let reviewers = #"[{"id":"g","displayName":"[x]\\Team","vote":0,"isContainer":true,"isRequired":true}]"#
        let state = try #require(try await review(reviewers: reviewers, evaluations: evaluations([("approved", true)]))?.reviewState)
        #expect(state.isReady == false)
    }

    @Test func `Required reviewer who approved stays ready`() async throws {
        let reviewers = #"[{"id":"b","displayName":"Bob","uniqueName":"bob@x.nl","vote":10,"isRequired":true}]"#
        let state = try #require(try await review(reviewers: reviewers, evaluations: evaluations([("approved", true)]))?.reviewState)
        #expect(state.isReady == true)
    }

    @Test func `One failing pull request does not stop the others`() async throws {
        let list = #"""
        {"value":[
         {"pullRequestId":17,"title":"PR 17","creationDate":"2025-10-15T10:00:00Z","isDraft":false,
          "createdBy":{"id":"u","displayName":"Jan"},"mergeStatus":"succeeded","reviewers":[],
          "repository":{"name":"api","project":{"name":"My Project","id":"project-guid"}}},
         {"pullRequestId":18,"title":"PR 18","creationDate":"2025-10-15T10:00:00Z","isDraft":false,
          "createdBy":{"id":"u","displayName":"Jan"},"mergeStatus":"succeeded","reviewers":[],
          "repository":{"name":"api","project":{"name":"My Project","id":"project-guid"}}}]}
        """#
        http.on("_apis/projects", body: projects)
        http.on("_apis/git/pullrequests?", body: list)
        http.on("pullRequests/17/threads", status: 500, body: "")
        http.on("pullRequests/18/threads", body: emptyThreads)
        http.on("_apis/policy/evaluations", body: evaluations([("approved", true)]))
        let provider = makeProvider(http)
        let prs = try await provider.openPullRequests()
        let result = try await provider.reviews(of: prs)
        #expect(result.count == 1)
        let ok = try #require(prs.first { $0.number == 18 })
        #expect(result[ok.dedupKey]?.reviewState?.isReady == true)
    }

    @Test func `System threads are skipped`() async throws {
        let threads = #"""
        {"value":[
         {"id":1,"comments":[
           {"id":1,"commentType":"system","publishedDate":"2025-10-15T11:00:00Z","author":{"id":"a","displayName":"Ann","uniqueName":"ann@x.nl"}},
           {"id":2,"commentType":"text","publishedDate":"2025-10-15T12:00:00Z","author":{"id":"a","displayName":"Ann","uniqueName":"ann@x.nl"}},
           {"id":3,"commentType":"text","isDeleted":true,"publishedDate":"2025-10-15T13:00:00Z","author":{"id":"a","displayName":"Ann","uniqueName":"ann@x.nl"}}]}]}
        """#
        let state = try #require(try await review(threads: threads)?.reviewState)
        #expect(state.comments.map(\.id) == ["1/2"])
        #expect(state.comments.first?.author == ReviewPerson(id: "a", name: "Ann"))
    }

    @Test func `Build service comments are bots`() async throws {
        let threads = #"""
        {"value":[{"id":4,"comments":[
          {"id":1,"commentType":"text","publishedDate":"2025-10-15T11:00:00Z","author":{"id":"s","displayName":"Project Collection Build Service (acme)","uniqueName":"vstfs:///Framework/Identity/x"}},
          {"id":2,"commentType":"text","publishedDate":"2025-10-15T12:00:00Z","author":{"id":"t","displayName":"Team Build Service","uniqueName":"build@acme.com"}},
          {"id":3,"commentType":"text","publishedDate":"2025-10-15T13:00:00Z","author":{"id":"a","displayName":"Ann","uniqueName":"ann@x.nl"}}]}]}
        """#
        let state = try #require(try await review(threads: threads)?.reviewState)
        #expect(state.comments.map(\.author.isBot) == [false, true, true])
    }

    @Test func `Edited comment keeps its id`() async throws {
        let threads = #"""
        {"value":[{"id":9,"comments":[
          {"id":1,"commentType":"text","publishedDate":"2025-10-15T11:00:00Z","lastUpdatedDate":"2025-10-16T11:00:00Z","author":{"id":"a","displayName":"Ann","uniqueName":"ann@x.nl"}}]}]}
        """#
        let state = try #require(try await review(threads: threads)?.reviewState)
        #expect(state.comments.map(\.id) == ["9/1"])
        #expect(state.comments.first?.createdAt == DateParsing.parse("2025-10-15T11:00:00Z"))
    }

    @Test func `Only the newest 50 comments`() async throws {
        let comments = (1...60).map {
            #"{"id":\#($0),"commentType":"text","publishedDate":"2025-10-15T10:\#(String(format: "%02d", $0 - 1)):00Z","author":{"id":"a","displayName":"Ann","uniqueName":"ann@x.nl"}}"#
        }
        let threads = #"{"value":[{"id":1,"comments":[\#(comments.joined(separator: ","))]}]}"#
        let state = try #require(try await review(threads: threads)?.reviewState)
        #expect(state.comments.count == 50)
        #expect(state.comments.first?.id == "1/60")
    }

    @Test func `Forbidden threads need permission`() async throws {
        #expect(try await review(threadsStatus: 403) == .needsPermission)
    }

    @Test func `Missing pull request is left out`() async throws {
        #expect(try await review(threadsStatus: 404) == nil)
    }

    @Test func `Evaluations are fetched once with checks and reviews`() async throws {
        http.on("_apis/projects", body: projects)
        http.on("_apis/git/pullrequests?", body: pullRequests())
        http.on("pullRequests/17/threads", body: emptyThreads)
        http.on("pullRequests/17/statuses", body: #"{"value":[]}"#)
        http.on("_apis/policy/evaluations", body: evaluations([("approved", true)]))
        let provider = makeProvider(http)
        let pr = try #require(try await provider.openPullRequests().first)

        let details = try await provider.details(of: [pr], coAuthorsOf: [], checksOf: [pr.dedupKey], reviewsOf: [pr.dedupKey])

        #expect(details.reviews[pr.dedupKey]?.reviewState?.isReady == true)
        #expect(details.checks[pr.dedupKey] == .counts(CheckCounts(passed: 1)))
        #expect(http.requests.filter { $0.url?.absoluteString.contains("_apis/policy/evaluations") == true }.count == 1)
        expectCalledHostsAreListed(
            called: Set(http.requests.compactMap { $0.url?.host() }), expected: ["dev.azure.com"], listed: ["dev.azure.com"]
        )
    }
}
