import Foundation
import Testing
@testable import PullwatchCore
import PullwatchTestSupport

@Suite struct PollEngineReviewTests {
    let provider = MockProvider()
    let clock = TestClock()
    let mona = ReviewPerson(id: "mona", name: "Mona")
    let hubot = ReviewPerson(id: "hubot", name: "Hubot", isBot: true)
    let me = ReviewPerson(id: "me", name: "Me")
    let lisa = ReviewPerson(id: "lisa", name: "Lisa")

    private func account(reviews: Bool = true) -> Account {
        var account = Account.fixture(id: fixedAccountId)
        account.setWatch(WatchSet(prs: true, tags: false, reviews: reviews), for: "proj/api")
        return account
    }

    private func makeEngine(store: JSONFileStore<SeenState>? = nil) -> PollEngine {
        let clock = clock
        let provider = provider
        return PollEngine(makeProvider: { _ in provider }, store: store, now: { clock.now })
    }

    private func poll(_ engine: PollEngine, account: Account? = nil, fetchReviews: Bool = true) async -> PollResult {
        await engine.poll(
            accounts: [account ?? self.account()], interval: 120, retention: .oneYear,
            fetchReviews: fetchReviews
        )
    }

    private func comment(_ id: String, by person: ReviewPerson) -> ReviewComment {
        ReviewComment(id: id, author: person, createdAt: .testStart)
    }

    private func state(
        approved: [ReviewPerson] = [], changes: [ReviewPerson] = [],
        comments: [ReviewComment] = [], ready: Bool? = nil
    ) -> PRReviews {
        .state(ReviewState(approvedBy: approved, changesRequestedBy: changes, comments: comments, isReady: ready))
    }

    private let pr = PullRequest.fixture(number: 5, authorId: "me", revision: "r1")

    /// Eerste poll (stil) met `first`, daarna een poll met `second`.
    private func run(_ first: PRReviews, then second: PRReviews, engine: PollEngine? = nil) async -> PollResult {
        let engine = engine ?? makeEngine()
        await provider.set(pullRequests: [pr])
        await provider.set(reviews: [pr.dedupKey: first])
        _ = await poll(engine)
        await provider.set(reviews: [pr.dedupKey: second])
        clock.advance(120)
        return await poll(engine)
    }

    @Test func `First fetch is silent`() async {
        await provider.set(pullRequests: [pr])
        await provider.set(reviews: [pr.dedupKey: state(approved: [mona], comments: [comment("c1", by: mona)], ready: true)])
        let result = await poll(makeEngine())
        #expect(result.reviewEvents.isEmpty)
        #expect(await provider.reviewRequests == [[pr.dedupKey]])
    }

    @Test func `New comment from someone else notifies with count and names`() async {
        let result = await run(
            state(comments: [comment("c1", by: mona)]),
            then: state(comments: [comment("c1", by: mona), comment("c2", by: mona), comment("c3", by: lisa)])
        )
        #expect(result.reviewEvents.map(\.kind) == [.comments])
        #expect(result.reviewEvents.first?.people == ["Mona", "Lisa"])
        #expect(result.reviewEvents.first?.count == 2)
        #expect(result.reviewEvents.first?.pullRequest.dedupKey == pr.dedupKey)
        #expect(result.reviewEvents.first?.pullRequest.reviews != nil)
    }

    @Test func `Own comment stays silent`() async {
        let result = await run(state(), then: state(comments: [comment("c1", by: me)]))
        #expect(result.reviewEvents.isEmpty)
    }

    @Test func `Bot comment stays silent`() async {
        let result = await run(state(), then: state(comments: [comment("c1", by: hubot)]))
        #expect(result.reviewEvents.isEmpty)
    }

    @Test func `New approval notifies`() async {
        let result = await run(state(), then: state(approved: [mona]))
        #expect(result.reviewEvents.map(\.kind) == [.approved])
        #expect(result.reviewEvents.first?.people == ["Mona"])
        #expect(result.reviewEvents.first?.count == 0)
    }

    @Test func `Own vote stays silent`() async {
        let result = await run(state(), then: state(approved: [me], changes: [me]))
        #expect(result.reviewEvents.isEmpty)
    }

    @Test func `Approval and ready in one poll gives only ready`() async {
        let result = await run(state(ready: false), then: state(approved: [mona], ready: true))
        #expect(result.reviewEvents.map(\.kind) == [.ready])
    }

    @Test func `Changes requested notifies and its summary is no comment`() async {
        let result = await run(
            state(),
            then: state(changes: [mona], comments: [comment("c1", by: mona), comment("c2", by: lisa)])
        )
        #expect(result.reviewEvents.map(\.kind).sorted { "\($0)" < "\($1)" } == [.changesRequested, .comments])
        let comments = result.reviewEvents.first { $0.kind == .comments }
        #expect(comments?.people == ["Lisa"])
        #expect(comments?.count == 1)
        #expect(result.reviewEvents.first { $0.kind == .changesRequested }?.people == ["Mona"])
    }

    @Test func `Ready notifies once`() async {
        let engine = makeEngine()
        let result = await run(state(ready: false), then: state(ready: true), engine: engine)
        #expect(result.reviewEvents.map(\.kind) == [.ready])
        clock.advance(120)
        #expect(await poll(engine).reviewEvents.isEmpty)
    }

    @Test func `Ready, unknown, ready stays silent`() async {
        let engine = makeEngine()
        let first = await run(state(ready: true), then: state(ready: nil), engine: engine)
        #expect(first.reviewEvents.isEmpty)
        await provider.set(reviews: [pr.dedupKey: state(ready: true)])
        clock.advance(120)
        #expect(await poll(engine).reviewEvents.isEmpty)
    }

    @Test func `Ready, not ready, ready notifies again`() async {
        let engine = makeEngine()
        _ = await run(state(ready: true), then: state(ready: false), engine: engine)
        await provider.set(reviews: [pr.dedupKey: state(ready: true)])
        clock.advance(120)
        #expect(await poll(engine).reviewEvents.map(\.kind) == [.ready])
    }

    @Test func `Ready after an unknown first state notifies`() async {
        let result = await run(state(ready: nil), then: state(ready: true))
        #expect(result.reviewEvents.map(\.kind) == [.ready])
    }

    @Test func `Stale mark after the repository was switched off is silent`() async {
        let engine = makeEngine()
        await provider.set(pullRequests: [pr])
        await provider.set(reviews: [pr.dedupKey: state()])
        _ = await poll(engine)
        // Eén poll met de schakelaar uit: de mark verdwijnt.
        clock.advance(120)
        _ = await poll(engine, account: account(reviews: false))
        await provider.set(reviews: [pr.dedupKey: state(approved: [mona], comments: [comment("c1", by: mona)])])
        clock.advance(120)
        #expect(await poll(engine).reviewEvents.isEmpty)
        await provider.set(reviews: [pr.dedupKey: state(approved: [mona, lisa], comments: [comment("c1", by: mona)])])
        clock.advance(120)
        #expect(await poll(engine).reviewEvents.map(\.kind) == [.approved])
    }

    @Test func `Long gap keeps notifying`() async {
        let result = await {
            let engine = makeEngine()
            await provider.set(pullRequests: [pr])
            await provider.set(reviews: [pr.dedupKey: state()])
            _ = await poll(engine)
            await provider.set(reviews: [pr.dedupKey: state(approved: [mona])])
            clock.advance(24 * 3600)
            return await poll(engine)
        }()
        #expect(result.reviewEvents.map(\.kind) == [.approved])
    }

    @Test func `Failed fetch keeps the marks`() async {
        let engine = makeEngine()
        await provider.set(pullRequests: [pr])
        await provider.set(reviews: [pr.dedupKey: state()])
        _ = await poll(engine)
        await provider.set(reviewError: .network("down"))
        clock.advance(120)
        _ = await poll(engine)
        await provider.set(reviewError: nil)
        await provider.set(reviews: [pr.dedupKey: state(approved: [mona])])
        clock.advance(120)
        #expect(await poll(engine).reviewEvents.map(\.kind) == [.approved])
    }

    @Test func `Drafts are not asked`() async {
        let draft = PullRequest.fixture(number: 6, authorId: "me", isDraft: true)
        await provider.set(pullRequests: [draft])
        await provider.set(reviews: [draft.dedupKey: state()])
        _ = await poll(makeEngine())
        #expect(await provider.reviewRequests.isEmpty)
    }

    @Test func `Repository without the switch is not asked`() async {
        await provider.set(pullRequests: [pr])
        await provider.set(reviews: [pr.dedupKey: state()])
        _ = await poll(makeEngine(), account: account(reviews: false))
        #expect(await provider.reviewRequests.isEmpty)
    }

    @Test func `Other people's pull requests are not asked`() async {
        let other = PullRequest.fixture(number: 7, authorId: "someone")
        await provider.set(pullRequests: [other])
        await provider.set(reviews: [other.dedupKey: state()])
        _ = await poll(makeEngine())
        #expect(await provider.reviewRequests.isEmpty)
    }

    @Test func `Nothing is asked when fetchReviews is off`() async {
        await provider.set(pullRequests: [pr])
        await provider.set(reviews: [pr.dedupKey: state()])
        _ = await poll(makeEngine(), fetchReviews: false)
        #expect(await provider.reviewRequests.isEmpty)
    }

    @Test func `Needs permission keeps the mark`() async {
        let engine = makeEngine()
        let result = await run(state(approved: [mona]), then: .needsPermission, engine: engine)
        #expect(result.reviewEvents.isEmpty)
        await provider.set(reviews: [pr.dedupKey: state(approved: [mona, lisa])])
        clock.advance(120)
        let next = await poll(engine)
        #expect(next.reviewEvents.map(\.kind) == [.approved])
        #expect(next.reviewEvents.first?.people == ["Lisa"])
    }

    @Test func `Marks survive a restart`() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = JSONFileStore<SeenState>(url: directory.appending(path: "seen.json"))
        await provider.set(pullRequests: [pr])
        await provider.set(reviews: [pr.dedupKey: state()])
        _ = await poll(makeEngine(store: store))
        await provider.set(reviews: [pr.dedupKey: state(approved: [mona])])
        clock.advance(120)

        let result = await poll(makeEngine(store: store))

        #expect(result.reviewEvents.map(\.kind) == [.approved])
        #expect(try store.load()?.reviews[pr.dedupKey]?.approvedBy == ["mona"])
    }
}
